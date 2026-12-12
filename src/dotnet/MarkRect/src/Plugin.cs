using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using Autodesk.AutoCAD.ApplicationServices;
using Autodesk.AutoCAD.DatabaseServices;
using Autodesk.AutoCAD.EditorInput;
using Autodesk.AutoCAD.Geometry;
using Autodesk.AutoCAD.GraphicsInterface;
using Autodesk.AutoCAD.Runtime;
using CoreApp = Autodesk.AutoCAD.ApplicationServices.Core.Application;
using AcPolyline = Autodesk.AutoCAD.DatabaseServices.Polyline;

[assembly: ExtensionApplication(typeof(MarkRect.Plugin))]
[assembly: CommandClass(typeof(MarkRect.Commands))]

namespace MarkRect
{
    /// <summary>
    /// Рамки рисуются временной графикой (transient graphics): это картинка поверх
    /// экрана, а не объекты чертежа. Их нет в DWG, они не печатаются, не выделяются
    /// и не попадают в буфер обмена.
    /// </summary>
    public sealed class Plugin : IExtensionApplication
    {
        internal const string EditLayer = "MARKRECT_EDIT";
        internal const double PaperWidth = 0.5;   // толщина рамки в листе, мм
        internal const short Red = 1;
        internal const short Green = 3;
        private const int HitPixels = 6;          // насколько точно надо попасть по рамке, пикселей

        private const int WM_LBUTTONDOWN = 0x0201;
        private const int WM_LBUTTONUP = 0x0202;
        private const int WM_LBUTTONDBLCLK = 0x0203;

        private static readonly HashSet<string> SaveCommands = new HashSet<string>
        {
            "QSAVE", "SAVE", "SAVEAS", "SAVEALL", "CLOSE", "CLOSEALL", "QUIT", "EXIT",
            "ETRANSMIT", "ARCHIVE", "WBLOCK"
        };

        [StructLayout(LayoutKind.Sequential)]
        internal struct POINT { public int X; public int Y; }

        [DllImport("user32.dll")]
        private static extern bool GetCursorPos(out POINT p);

        /// <summary>Рамка, нарисованная на экране.</summary>
        internal sealed class Drawn
        {
            public Document Owner;
            public Mark M;
            public AcPolyline Pl;
            public IntegerCollection Vps;
            public bool Green;
        }

        /// <summary>Состояние одного открытого чертежа.</summary>
        internal sealed class DocState
        {
            public bool Editing;
            public bool EditPaper;
            public ObjectId EditBtr;
            public Dictionary<ObjectId, string> EditMap;
            public string SaveKey;
            public Point3d LastPt;
            public bool HasPt;
            public POINT Cur;
            public int PtCvport;
            public PointMonitorEventHandler Pm;
            public CommandEventHandler CmdStart;
            public LayoutSwitchingEventHandler LayoutSwitching;
            public LayoutSwitchedEventHandler LayoutSwitched;
            public CommandEventHandler CmdEnd;
            public DatabaseIOEventHandler BeginSave;
            public DatabaseIOEventHandler SaveDone;
        }

        internal static readonly Dictionary<Document, DocState> States = new Dictionary<Document, DocState>();
        private static readonly List<Drawn> AllDrawn = new List<Drawn>();
        private static readonly List<AcPolyline> Zombies = new List<AcPolyline>();
        private static bool _on = true;
        private static bool _swallowUp;

        // Временную графику трогаем только в двух безопасных местах:
        //  - СТИРАЕМ до переключения листа/чертежа, пока его видовые экраны живы;
        //  - РИСУЕМ на Idle, когда AutoCAD закончил переключение и ничем не занят.
        // Раньше рамки стирались и рисовались прямо в событиях «чертёж
        // активирован» / «лист переключён»: к этому моменту старых видовых экранов
        // уже нет, а стирание шло по их номерам. Шамиль ловил вылет AutoCAD ровно
        // при открытии нового чертежа и переключении листа (#016).
        private static bool _dirty = true;
        private static Drawn _pendingToggle;
        private static Document _pendingToggleDoc;
        private static Document _shownDoc;   // чей набор рамок сейчас нарисован

        // ===================================================================
        //  Загрузка
        // ===================================================================

        public void Initialize()
        {
            try
            {
                _on = Store.On;
                var dm = CoreApp.DocumentManager;
                foreach (Document d in dm) Attach(d);
                dm.DocumentCreated += (s, e) => Safe(() => Attach(e.Document));
                dm.DocumentToBeDestroyed += (s, e) => Safe(() => Detach(e.Document));
                dm.DocumentToBeDeactivated += (s, e) => Safe(() => EraseOwn(e.Document));
                dm.DocumentActivated += (s, e) => { _dirty = true; };
                CoreApp.PreTranslateMessage += OnMessage;
                CoreApp.Idle += OnIdle;
                _dirty = true;   // первая отрисовка - на Idle, не во время загрузки
                // Состояние вкл/выкл берётся из settings.txt и переживает перезапуск
                // AutoCAD: выключенный плагин не рисует и не перехватывает щелчки.
                Msg(dm.MdiActiveDocument, _on
                    ? "\nMarkRect загружен (включено). Справка: MKHELP"
                    : "\nMarkRect загружен (выключено, рамки скрыты). Включить: MK");
            }
            catch (System.Exception ex)
            {
                Msg(CoreApp.DocumentManager.MdiActiveDocument, "\nMarkRect: ошибка загрузки: " + ex.Message);
            }
        }

        public void Terminate() { }

        internal static void Safe(Action a)
        {
            try { a(); }
            catch (System.Exception ex)
            {
                try { Msg(CoreApp.DocumentManager.MdiActiveDocument, "\nMarkRect ошибка: " + ex.Message); }
                catch { }
            }
        }

        internal static void Msg(Document doc, string text)
        {
            if (doc == null) return;
            try { doc.Editor.WriteMessage(text); } catch { }
        }

        internal static int Int(string sysvar) => Convert.ToInt32(CoreApp.GetSystemVariable(sysvar));

        internal static string CurTab() => ((string)CoreApp.GetSystemVariable("CTAB")).ToUpperInvariant();

        internal static bool InModel() => Int("TILEMODE") == 1;

        internal static string KeyFromPath(string path)
        {
            try { return Path.GetFullPath(path).ToUpperInvariant(); }
            catch { return (path ?? "").ToUpperInvariant(); }
        }

        internal static string DocKey(Document doc)
        {
            return doc.IsNamedDrawing
                ? KeyFromPath(doc.Name)
                : "*NEW*" + Path.GetFileName(doc.Name).ToUpperInvariant();
        }

        internal static DocState State(Document doc)
        {
            if (doc == null) return null;
            DocState st;
            if (!States.TryGetValue(doc, out st)) { Attach(doc); States.TryGetValue(doc, out st); }
            return st;
        }

        internal static bool IsOn => _on;

        internal static void SetOn(bool on)
        {
            Store.On = on;
            _on = on;
        }

        // ===================================================================
        //  Подписка на события чертежа
        // ===================================================================

        private static void Attach(Document doc)
        {
            if (doc == null || States.ContainsKey(doc)) return;
            var st = new DocState();
            States[doc] = st;

            st.Pm = (s, e) =>
            {
                if (!_on) return;   // выключен - не тратим время на каждое движение мыши
                try
                {
                    st.LastPt = e.Context.RawPoint;
                    st.HasPt = true;
                    GetCursorPos(out st.Cur);
                    st.PtCvport = Int("CVPORT");
                }
                catch { }
            };
            doc.Editor.PointMonitor += st.Pm;

            // Перед сохранением / закрытием: если замок открыт, правки рамок
            // запоминаются, а временные полилинии убираются из чертежа.
            st.LayoutSwitching = (s, e) => Safe(() => EraseOwn(doc));
            st.LayoutSwitched = (s, e) => { _dirty = true; };
            doc.LayoutSwitching += st.LayoutSwitching;
            doc.LayoutSwitched += st.LayoutSwitched;

            st.CmdStart = (s, e) => Safe(() =>
            {
                var cmd = e.GlobalCommandName.ToUpperInvariant();
                // VPORTS пересоздаёт видовые экраны модели: стираем, пока старые живы
                if (cmd == "VPORTS" || cmd == "-VPORTS") EraseOwn(doc);
                if (st.Editing && SaveCommands.Contains(cmd))
                {
                    CommitEdit(doc, st, false);
                    Msg(doc, "\nMarkRect: перед сохранением правки рамок запомнены, замок закрыт.");
                }
            });
            doc.CommandWillStart += st.CmdStart;

            st.CmdEnd = (s, e) => Safe(() =>
            {
                var c = e.GlobalCommandName.ToUpperInvariant();
                if (c == "UNDO" || c == "U" || c == "REDO" || c == "MREDO")
                {
                    // отмена могла вернуть в чертёж полилинии режима правки - убираем
                    if (!st.Editing && HasLayer(doc.Database, EditLayer))
                        using (doc.LockDocument()) RemoveLayerContents(doc.Database, EditLayer, null);
                    _dirty = true;
                }
                else if (c == "VPORTS" || c == "-VPORTS")
                    _dirty = true;
            });
            doc.CommandEnded += st.CmdEnd;

            st.BeginSave = (s, e) => Safe(() => { st.SaveKey = DocKey(doc); });
            st.SaveDone = (s, e) => Safe(() => Store.Migrate(st.SaveKey, KeyFromPath(e.FileName)));
            doc.Database.BeginSave += st.BeginSave;
            doc.Database.SaveComplete += st.SaveDone;
        }

        private static void Detach(Document doc)
        {
            DocState st;
            if (doc == null || !States.TryGetValue(doc, out st)) return;
            try
            {
                doc.Editor.PointMonitor -= st.Pm;
                doc.CommandWillStart -= st.CmdStart;
                doc.CommandEnded -= st.CmdEnd;
                doc.LayoutSwitching -= st.LayoutSwitching;
                doc.LayoutSwitched -= st.LayoutSwitched;
                doc.Database.BeginSave -= st.BeginSave;
                doc.Database.SaveComplete -= st.SaveDone;
            }
            catch { }

            // Графику закрываемого чертежа не трогаем: его виды уже разбираются.
            // Объекты держим в памяти, а не освобождаем: освобождать то, на что
            // ещё может ссылаться графика AutoCAD, опаснее, чем не освобождать.
            foreach (var d in AllDrawn.Where(x => x.Owner == doc).ToList())
            {
                Zombies.Add(d.Pl);
                AllDrawn.Remove(d);
            }
            if (_pendingToggleDoc == doc) { _pendingToggle = null; _pendingToggleDoc = null; }
            States.Remove(doc);
        }

        // ===================================================================
        //  Отрисовка
        // ===================================================================

        private static IntegerCollection ViewportsFor(Document doc, bool model)
        {
            var ic = new IntegerCollection();
            var db = doc.Database;
            try
            {
                using (var tr = db.TransactionManager.StartOpenCloseTransaction())
                {
                    if (model)
                    {
                        var vt = (ViewportTable)tr.GetObject(db.ViewportTableId, OpenMode.ForRead);
                        foreach (ObjectId id in vt)
                        {
                            var r = (ViewportTableRecord)tr.GetObject(id, OpenMode.ForRead);
                            if (r.Name == "*Active" && r.Number > 0) ic.Add(r.Number);
                        }
                    }
                    else
                    {
                        var lm = LayoutManager.Current;
                        var lay = (Layout)tr.GetObject(lm.GetLayoutId(lm.CurrentLayout), OpenMode.ForRead);
                        var vps = lay.GetViewports();
                        if (vps != null && vps.Count > 0)
                        {
                            var vp = (Autodesk.AutoCAD.DatabaseServices.Viewport)tr.GetObject(vps[0], OpenMode.ForRead);
                            if (vp.Number > 0) ic.Add(vp.Number);
                        }
                    }
                    tr.Commit();
                }
            }
            catch { }
            if (ic.Count == 0) ic.Add(model ? Int("CVPORT") : 1);
            return ic;
        }

        internal static AcPolyline NewPolyline(Mark m, bool green)
        {
            var pl = new AcPolyline(4);
            pl.AddVertexAt(0, new Point2d(m.X1, m.Y1), 0, 0, 0);
            pl.AddVertexAt(1, new Point2d(m.X2, m.Y1), 0, 0, 0);
            pl.AddVertexAt(2, new Point2d(m.X2, m.Y2), 0, 0, 0);
            pl.AddVertexAt(3, new Point2d(m.X1, m.Y2), 0, 0, 0);
            pl.Closed = true;
            pl.ColorIndex = green ? Green : Red;
            pl.LineWeight = LineWeight.LineWeight050;
            if (m.Paper) pl.ConstantWidth = PaperWidth;
            return pl;
        }

        /// <summary>
        /// Стереть рамки чертежа. Только для активного чертежа и только пока его
        /// видовые экраны те же, на которых рамки рисовались: до переключения
        /// листа, до смены чертежа, до VPORTS, либо из команды/Idle без переключения.
        /// </summary>
        internal static void EraseOwn(Document doc)
        {
            _pendingToggle = null;
            _pendingToggleDoc = null;
            if (doc == null || doc != CoreApp.DocumentManager.MdiActiveDocument) return;
            if (_shownDoc == doc) _shownDoc = null;
            var tm = TransientManager.CurrentTransientManager;
            foreach (var d in AllDrawn.Where(x => x.Owner == doc).ToList())
            {
                try { tm.EraseTransient(d.Pl, d.Vps); } catch { }
                // Полилинию НЕ освобождаем (Dispose), даже если стирание прошло.
                // Если AutoCAD всё же держит ссылку на неё в каком-то виде, он
                // нарисует её при ближайшей перерисовке, то есть при прокрутке
                // или зуме, и упадёт на освобождённой памяти (П101). Пара сотен
                // байт на рамку за сеанс — цена, которую можно заплатить.
                Zombies.Add(d.Pl);
                AllDrawn.Remove(d);
            }
        }

        /// <summary>Отложенная работа: перерисовка после переключений и переключение цвета по щелчку.</summary>
        private static void OnIdle(object sender, EventArgs e)
        {
            try
            {
                var doc = CoreApp.DocumentManager.MdiActiveDocument;
                if (doc == null || !doc.Editor.IsQuiescent) return;
                if (_shownDoc != doc) _dirty = true;   // например, вернулись в AutoCAD из другой программы
                if (_dirty)
                {
                    _dirty = false;
                    Safe(() => Refresh(doc));
                }
                if (_pendingToggle != null)
                {
                    var d = _pendingToggle;
                    var owner = _pendingToggleDoc;
                    _pendingToggle = null;
                    _pendingToggleDoc = null;
                    if (owner == doc && AllDrawn.Contains(d)) Safe(() => Toggle(doc, d));
                }
            }
            catch { }
        }

        /// <summary>Перерисовать рамки активного чертежа по файлам.</summary>
        internal static void Refresh(Document doc)
        {
            var dm = CoreApp.DocumentManager;
            if (doc == null || doc != dm.MdiActiveDocument) return;
            var st = State(doc);
            if (st == null) return;

            _on = Store.On;
            EraseOwn(doc);
            _shownDoc = doc;
            if (!_on) return;

            bool model = InModel();
            var tab = CurTab();
            var greens = Store.Greens(DocKey(doc));
            var vps = ViewportsFor(doc, model);
            var tm = TransientManager.CurrentTransientManager;

            foreach (var m in Store.ReadMarks())
            {
                if (m.Paper == model) continue;
                if (st.Editing && st.EditPaper == m.Paper) continue;   // при открытом замке вместо них полилинии
                bool green = greens.Contains(tab + "|" + m.Id);
                var pl = NewPolyline(m, green);
                tm.AddTransient(pl, TransientDrawingMode.Main, 128, vps);
                AllDrawn.Add(new Drawn { Owner = doc, M = m, Pl = pl, Vps = vps, Green = green });
            }
            try { doc.Editor.UpdateScreen(); } catch { }
        }

        internal static void Toggle(Document doc, Drawn d)
        {
            d.Green = !d.Green;
            d.Pl.ColorIndex = d.Green ? Green : Red;
            TransientManager.CurrentTransientManager.UpdateTransient(d.Pl, d.Vps);
            Store.SetGreen(DocKey(doc), CurTab(), d.M.Id, d.Green);
            try { doc.Editor.UpdateScreen(); } catch { }
            Report(doc);
        }

        internal static void Report(Document doc)
        {
            var mine = AllDrawn.Where(d => d.Owner == doc).ToList();
            int red = mine.Count(d => !d.Green);
            Msg(doc, "\nMarkRect: на этом листе осталось исправить " + red + " из " + mine.Count +
                     (red == 0 && mine.Count > 0 ? ". Всё готово!" : "."));
        }

        // ===================================================================
        //  Попадание по рамке
        // ===================================================================

        internal static double PixelSize()
        {
            try
            {
                var ss = (Point2d)CoreApp.GetSystemVariable("SCREENSIZE");
                var vs = Convert.ToDouble(CoreApp.GetSystemVariable("VIEWSIZE"));
                if (ss.Y > 0) return vs / ss.Y;
            }
            catch { }
            return 0.0;
        }

        /// <summary>Рамка, по линии которой попали (самая маленькая, если их несколько).</summary>
        internal static Drawn HitBorder(Document doc, Point3d p, double tol)
        {
            Drawn best = null;
            foreach (var d in AllDrawn)
            {
                if (d.Owner != doc) continue;
                var m = d.M;
                double t = tol + (m.Paper ? PaperWidth / 2 : 0);
                bool outer = p.X >= m.X1 - t && p.X <= m.X2 + t && p.Y >= m.Y1 - t && p.Y <= m.Y2 + t;
                bool inner = p.X > m.X1 + t && p.X < m.X2 - t && p.Y > m.Y1 + t && p.Y < m.Y2 - t;
                if (outer && !inner && (best == null || m.Area < best.M.Area)) best = d;
            }
            return best;
        }

        /// <summary>Рамка, внутри которой точка (самая маленькая).</summary>
        internal static Drawn HitInside(Document doc, Point3d p, double tol)
        {
            Drawn best = null;
            foreach (var d in AllDrawn)
            {
                if (d.Owner != doc) continue;
                var m = d.M;
                double t = tol + (m.Paper ? PaperWidth / 2 : 0);
                bool outer = p.X >= m.X1 - t && p.X <= m.X2 + t && p.Y >= m.Y1 - t && p.Y <= m.Y2 + t;
                if (outer && (best == null || m.Area < best.M.Area)) best = d;
            }
            return best;
        }

        /// <summary>Щелчок мышью без команды.</summary>
        private static void OnMessage(object sender, PreTranslateMessageEventArgs e)
        {
            try
            {
                int msg = (int)e.Message.message;
                if (msg == WM_LBUTTONUP)
                {
                    if (_swallowUp) { _swallowUp = false; e.Handled = true; }
                    return;
                }
                if (msg != WM_LBUTTONDOWN && msg != WM_LBUTTONDBLCLK) return;
                if (!_on) return;

                var doc = CoreApp.DocumentManager.MdiActiveDocument;
                if (doc == null) return;
                DocState st;
                if (!States.TryGetValue(doc, out st) || !st.HasPt) return;

                // курсор должен стоять в поле чертежа (там, где его видел PointMonitor)
                POINT c;
                if (!GetCursorPos(out c) || c.X != st.Cur.X || c.Y != st.Cur.Y) return;
                if (Int("CMDACTIVE") != 0 || !doc.Editor.IsQuiescent) return;

                bool model = InModel();
                int cv = Int("CVPORT");
                if (!model && cv != 1) return;        // в листе, но внутри видового экрана
                if (st.PtCvport != cv) return;

                var d = HitBorder(doc, st.LastPt, HitPixels * PixelSize());
                if (d == null) return;

                e.Handled = true;
                _swallowUp = true;
                // Саму графику меняем на Idle, а не внутри обработки сообщения мыши.
                _pendingToggle = d;
                _pendingToggleDoc = doc;
            }
            catch { }
        }

        // ===================================================================
        //  Режим редактирования (замок открыт)
        // ===================================================================

        internal static bool HasLayer(Database db, string name)
        {
            using (var tr = db.TransactionManager.StartOpenCloseTransaction())
            {
                var lt = (LayerTable)tr.GetObject(db.LayerTableId, OpenMode.ForRead);
                bool has = lt.Has(name);
                tr.Commit();
                return has;
            }
        }

        internal static ObjectId EnsureLayer(Database db, Transaction tr, string name, short color)
        {
            var lt = (LayerTable)tr.GetObject(db.LayerTableId, OpenMode.ForRead);
            if (lt.Has(name))
            {
                var id = lt[name];
                var r = (LayerTableRecord)tr.GetObject(id, OpenMode.ForWrite);
                if (r.IsLocked) r.IsLocked = false;
                if (r.IsOff) r.IsOff = false;
                if (r.IsFrozen && db.Clayer != id) r.IsFrozen = false;
                return id;
            }
            lt.UpgradeOpen();
            var ltr = new LayerTableRecord
            {
                Name = name,
                Color = Autodesk.AutoCAD.Colors.Color.FromColorIndex(Autodesk.AutoCAD.Colors.ColorMethod.ByAci, color),
                IsPlottable = false
            };
            var newId = lt.Add(ltr);
            tr.AddNewlyCreatedDBObject(ltr, true);
            return newId;
        }

        internal static ObjectId AddEditPolyline(Database db, Transaction tr, ObjectId btrId, Mark m, bool green)
        {
            var layer = EnsureLayer(db, tr, EditLayer, Red);
            var btr = (BlockTableRecord)tr.GetObject(btrId, OpenMode.ForWrite);
            var pl = NewPolyline(m, green);
            pl.SetDatabaseDefaults(db);
            pl.LayerId = layer;
            pl.ColorIndex = green ? Green : Red;
            pl.LineWeight = LineWeight.LineWeight050;
            var id = btr.AppendEntity(pl);
            tr.AddNewlyCreatedDBObject(pl, true);
            return id;
        }

        /// <summary>Запомнить рамки, нарисованные полилиниями, и убрать полилинии из чертежа.</summary>
        internal static bool CommitEdit(Document doc, DocState st, bool interactive)
        {
            var db = doc.Database;
            var all = Store.ReadMarks();
            var others = all.Where(m => m.Paper != st.EditPaper).ToList();
            int before = all.Count - others.Count;
            int next = int.Parse(Store.NextId(all));
            var used = new HashSet<string>();
            var mine = new List<Mark>();

            using (doc.LockDocument())
            {
                using (var tr = db.TransactionManager.StartTransaction())
                {
                    var lt = (LayerTable)tr.GetObject(db.LayerTableId, OpenMode.ForRead);
                    if (lt.Has(EditLayer) && st.EditBtr.IsValid && !st.EditBtr.IsErased)
                    {
                        var layerId = lt[EditLayer];
                        var btr = (BlockTableRecord)tr.GetObject(st.EditBtr, OpenMode.ForRead);
                        foreach (ObjectId id in btr)
                        {
                            var pl = tr.GetObject(id, OpenMode.ForRead) as AcPolyline;
                            if (pl == null || pl.LayerId != layerId || pl.NumberOfVertices < 2) continue;
                            double x1 = double.MaxValue, y1 = double.MaxValue, x2 = double.MinValue, y2 = double.MinValue;
                            for (int i = 0; i < pl.NumberOfVertices; i++)
                            {
                                var p = pl.GetPoint2dAt(i);
                                x1 = Math.Min(x1, p.X); y1 = Math.Min(y1, p.Y);
                                x2 = Math.Max(x2, p.X); y2 = Math.Max(y2, p.Y);
                            }
                            if (x2 - x1 < 1e-9 || y2 - y1 < 1e-9) continue;
                            string mid;
                            if (!(st.EditMap != null && st.EditMap.TryGetValue(id, out mid) && used.Add(mid)))
                            {
                                mid = (next++).ToString();
                                used.Add(mid);
                            }
                            mine.Add(Mark.Make(mid, st.EditPaper, x1, y1, x2, y2));
                        }
                    }
                    tr.Commit();
                }

                if (before > 0 && mine.Count == 0)
                {
                    if (interactive)
                    {
                        var pko = new PromptKeywordOptions(
                            "\nНа листе нет ни одной рамки. Удалить из памяти все рамки (" + before + " шт.)?");
                        pko.Keywords.Add("Yes", "Да", "Да");
                        pko.Keywords.Add("No", "Нет", "Нет");
                        pko.Keywords.Default = "No";
                        pko.AllowNone = true;
                        var r = doc.Editor.GetKeywords(pko);
                        if (r.Status != PromptStatus.OK || r.StringResult != "Yes")
                        {
                            Msg(doc, "\nMarkRect: отменено, замок по-прежнему открыт.");
                            return false;
                        }
                    }
                    else
                    {
                        mine = null;   // без вопроса всё стирать не будем
                    }
                }

                if (mine != null) Store.WriteMarks(others.Concat(mine));
                RemoveLayerContents(db, EditLayer, null);
            }

            st.Editing = false;
            st.EditMap = null;
            // Может вызываться в начале QSAVE/CLOSE: перерисуем, когда AutoCAD освободится.
            _dirty = true;
            return true;
        }

        /// <summary>Удалить все объекты слоя во всех листах и модели, затем сам слой (и регистрацию, если дана).</summary>
        internal static int RemoveLayerContents(Database db, string layerName, string regApp)
        {
            int n = 0;
            ObjectId layerId = ObjectId.Null;
            using (var tr = db.TransactionManager.StartTransaction())
            {
                var lt = (LayerTable)tr.GetObject(db.LayerTableId, OpenMode.ForRead);
                if (lt.Has(layerName))
                {
                    layerId = lt[layerName];
                    var lr = (LayerTableRecord)tr.GetObject(layerId, OpenMode.ForWrite);
                    lr.IsLocked = false;
                    var bt = (BlockTable)tr.GetObject(db.BlockTableId, OpenMode.ForRead);
                    foreach (ObjectId bid in bt)
                    {
                        var btr = (BlockTableRecord)tr.GetObject(bid, OpenMode.ForRead);
                        if (!btr.IsLayout) continue;
                        foreach (ObjectId id in btr)
                        {
                            var ent = tr.GetObject(id, OpenMode.ForRead) as Entity;
                            if (ent == null || ent.LayerId != layerId) continue;
                            ent.UpgradeOpen();
                            ent.Erase();
                            n++;
                        }
                    }
                }
                tr.Commit();
            }

            using (var tr = db.TransactionManager.StartTransaction())
            {
                if (!layerId.IsNull)
                {
                    if (db.Clayer == layerId) db.Clayer = db.LayerZero;
                    var ids = new ObjectIdCollection { layerId };
                    db.Purge(ids);
                    if (ids.Count == 1) tr.GetObject(layerId, OpenMode.ForWrite).Erase();
                }
                if (regApp != null)
                {
                    var rt = (RegAppTable)tr.GetObject(db.RegAppTableId, OpenMode.ForRead);
                    if (rt.Has(regApp))
                    {
                        var ids = new ObjectIdCollection { rt[regApp] };
                        db.Purge(ids);
                        if (ids.Count == 1) tr.GetObject(rt[regApp], OpenMode.ForWrite).Erase();
                    }
                }
                tr.Commit();
            }
            return n;
        }
    }
}
