using System.Collections.Generic;
using System.Linq;
using Autodesk.AutoCAD.ApplicationServices;
using Autodesk.AutoCAD.DatabaseServices;
using Autodesk.AutoCAD.EditorInput;
using Autodesk.AutoCAD.Geometry;
using Autodesk.AutoCAD.Runtime;
using CoreApp = Autodesk.AutoCAD.ApplicationServices.Core.Application;

namespace MarkRect
{
    public static class Commands
    {
        private static Document Doc => CoreApp.DocumentManager.MdiActiveDocument;

        /// <summary>Если в листе активен видовой экран - выйти в лист.</summary>
        private static bool PrepareSpace(Editor ed)
        {
            bool paper = !Plugin.InModel();
            if (paper && Plugin.Int("CVPORT") != 1) ed.SwitchToPaperSpace();
            return paper;
        }

        [CommandMethod("MK")]
        public static void CmdOnOff()
        {
            var doc = Doc;
            Plugin.Safe(() =>
            {
                Plugin.SetOn(!Plugin.IsOn);
                Plugin.Refresh(doc);
                if (Plugin.IsOn)
                {
                    Plugin.Msg(doc, "\nMarkRect: ВКЛЮЧЕНО. Останется включённым и после перезапуска AutoCAD.");
                    Plugin.Report(doc);
                }
                else Plugin.Msg(doc, "\nMarkRect: ВЫКЛЮЧЕНО. Рамки скрыты во всех чертежах и останутся скрытыми после перезапуска. Включить: MK");
            });
        }

        [CommandMethod("MKADD")]
        public static void CmdAdd()
        {
            var doc = Doc;
            var ed = doc.Editor;
            var db = doc.Database;
            var st = Plugin.State(doc);
            if (!Plugin.IsOn)
            {
                Plugin.SetOn(true);
                Plugin.Msg(doc, "\nMarkRect: был выключен, ВКЛЮЧАЮ (так и останется после перезапуска; выключить: MK).");
            }
            bool paper = PrepareSpace(ed);

            if (st.Editing && st.EditPaper == paper && db.CurrentSpaceId != st.EditBtr)
            {
                Plugin.Msg(doc, "\nMarkRect: замок открыт на другом листе. Сначала MKLOCK.");
                return;
            }

            int n = 0;
            while (true)
            {
                var po = new PromptPointOptions("\nПервый угол рамки <Enter - закончить>: ") { AllowNone = true };
                var r1 = ed.GetPoint(po);
                if (r1.Status != PromptStatus.OK) break;
                var r2 = ed.GetCorner(new PromptCornerOptions("\nПротивоположный угол: ", r1.Value));
                if (r2.Status != PromptStatus.OK) break;

                var ucs = ed.CurrentUserCoordinateSystem;
                var a = r1.Value.TransformBy(ucs);
                var b = r2.Value.TransformBy(ucs);
                if (System.Math.Abs(a.X - b.X) < 1e-9 || System.Math.Abs(a.Y - b.Y) < 1e-9)
                {
                    Plugin.Msg(doc, "\nРамка нулевого размера, пропускаю.");
                    continue;
                }

                Plugin.Safe(() =>
                {
                    if (st.Editing && st.EditPaper == paper)
                    {
                        // замок открыт - рисуем полилинию, запомнится по MKLOCK
                        using (var tr = db.TransactionManager.StartTransaction())
                        {
                            Plugin.AddEditPolyline(db, tr, st.EditBtr, Mark.Make("", paper, a.X, a.Y, b.X, b.Y), false);
                            tr.Commit();
                        }
                    }
                    else
                    {
                        var marks = Store.ReadMarks();
                        marks.Add(Mark.Make(Store.NextId(marks), paper, a.X, a.Y, b.X, b.Y));
                        Store.WriteMarks(marks);
                        Plugin.Refresh(doc);
                    }
                });
                n++;
            }

            if (n > 0)
            {
                Plugin.Msg(doc, "\nMarkRect: добавлено рамок: " + n +
                                (st.Editing && st.EditPaper == paper ? " (запомнятся по MKLOCK)." : ", запомнены."));
                if (!st.Editing) Plugin.Report(doc);
            }
        }

        [CommandMethod("MKEDIT")]
        public static void CmdEdit()
        {
            var doc = Doc;
            var ed = doc.Editor;
            var db = doc.Database;
            var st = Plugin.State(doc);
            if (st.Editing)
            {
                Plugin.Msg(doc, "\nMarkRect: замок уже открыт. Закончить: MKLOCK.");
                return;
            }
            if (!Plugin.IsOn)
            {
                Plugin.SetOn(true);
                Plugin.Msg(doc, "\nMarkRect: был выключен, ВКЛЮЧАЮ (так и останется после перезапуска; выключить: MK).");
            }
            bool paper = PrepareSpace(ed);

            Plugin.Safe(() =>
            {
                var greens = Store.Greens(Plugin.DocKey(doc));
                var tab = Plugin.CurTab();
                var map = new Dictionary<ObjectId, string>();
                var space = db.CurrentSpaceId;
                using (var tr = db.TransactionManager.StartTransaction())
                {
                    foreach (var m in Store.ReadMarks().Where(x => x.Paper == paper))
                        map[Plugin.AddEditPolyline(db, tr, space, m, greens.Contains(tab + "|" + m.Id))] = m.Id;
                    tr.Commit();
                }
                st.Editing = true;
                st.EditPaper = paper;
                st.EditBtr = space;
                st.EditMap = map;
                Plugin.Refresh(doc);
            });

            Plugin.Msg(doc,
                "\nMarkRect: ЗАМОК ОТКРЫТ. Рамки стали обычными полилиниями на слое " + Plugin.EditLayer + "." +
                "\n  Двигай, растягивай ручками, копируй, удаляй. Новые: MKADD или RECTANG на этом слое." +
                "\n  Закончил: MKLOCK. Полилинии уберутся из чертежа, рамки запомнятся." +
                "\n  Если сохранишь чертёж раньше, MKLOCK сработает сам.");
        }

        [CommandMethod("MKLOCK")]
        public static void CmdLock()
        {
            var doc = Doc;
            var st = Plugin.State(doc);
            if (!st.Editing)
            {
                Plugin.Msg(doc, "\nMarkRect: замок и так закрыт.");
                return;
            }
            Plugin.Safe(() =>
            {
                if (Plugin.CommitEdit(doc, st, true))
                {
                    Plugin.Refresh(doc);   // внутри команды лист не переключается - рисовать можно сразу
                    Plugin.Msg(doc, "\nMarkRect: рамки запомнены. ЗАМОК ЗАКРЫТ.");
                    Plugin.Report(doc);
                }
            });
        }

        [CommandMethod("MKRESET")]
        public static void CmdReset()
        {
            var doc = Doc;
            var pko = new PromptKeywordOptions("\nСбросить ВСЕ рамки этого чертежа в красный?");
            pko.Keywords.Add("Yes", "Да", "Да");
            pko.Keywords.Add("No", "Нет", "Нет");
            pko.Keywords.Default = "No";
            pko.AllowNone = true;
            var r = doc.Editor.GetKeywords(pko);
            if (r.Status != PromptStatus.OK || r.StringResult != "Yes") return;
            Plugin.Safe(() =>
            {
                Store.ClearDoc(Plugin.DocKey(doc));
                Plugin.Refresh(doc);
                Plugin.Msg(doc, "\nMarkRect: все рамки снова красные.");
                Plugin.Report(doc);
            });
        }

        [CommandMethod("MKT")]
        public static void CmdPickToggle()
        {
            var doc = Doc;
            var ed = doc.Editor;
            PrepareSpace(ed);
            while (true)
            {
                var po = new PromptPointOptions("\nУкажи рамку <Enter - выход>: ") { AllowNone = true };
                var r = ed.GetPoint(po);
                if (r.Status != PromptStatus.OK) break;
                var p = r.Value.TransformBy(ed.CurrentUserCoordinateSystem);
                var d = Plugin.HitInside(doc, p, 6 * Plugin.PixelSize());
                if (d == null) Plugin.Msg(doc, "\nТут нет рамки.");
                else Plugin.Safe(() => Plugin.Toggle(doc, d));
            }
        }

        [CommandMethod("MKSYNC")]
        public static void CmdSync()
        {
            var doc = Doc;
            Plugin.Safe(() =>
            {
                Plugin.Refresh(doc);
                Plugin.Msg(doc, "\nMarkRect: рамки перерисованы по файлу.");
                Plugin.Report(doc);
            });
        }

        /// <summary>Убрать из чертежа остатки LISP-версии (слой MARK_PRAVKI).</summary>
        [CommandMethod("MKCLEAN")]
        public static void CmdClean()
        {
            var doc = Doc;
            Plugin.Safe(() =>
            {
                int n = Plugin.RemoveLayerContents(doc.Database, "MARK_PRAVKI", "MARKRECT");
                var st = Plugin.State(doc);
                if (st != null && !st.Editing)
                    n += Plugin.RemoveLayerContents(doc.Database, Plugin.EditLayer, null);
                Plugin.Msg(doc, "\nMarkRect: удалено лишних объектов из чертежа: " + n + ".");
            });
        }

        [CommandMethod("MKHELP")]
        public static void CmdHelp()
        {
            var doc = Doc;
            var st = Plugin.State(doc);
            Plugin.Msg(doc,
                "\n--- MarkRect ---" +
                "\n  MK      - включить / выключить" +
                "\n  MKADD   - нарисовать новую рамку" +
                "\n  MKEDIT  - открыть замок (двигать / удалять рамки)" +
                "\n  MKLOCK  - запомнить правки и закрыть замок" +
                "\n  MKRESET - все рамки этого чертежа в красный" +
                "\n  MKT     - переключать цвет указанием" +
                "\n  MKSYNC  - перерисовать рамки" +
                "\n  MKCLEAN - убрать из чертежа остатки LISP-версии и режима правки" +
                "\n  Щелчок по линии рамки - красный / зелёный." +
                "\n  Рамки не являются объектами чертежа: не сохраняются и не печатаются." +
                "\n  Файл рамок:    " + Store.MarksFile +
                "\n  Файл статусов: " + Store.StatusFile +
                "\n  Сейчас: " + (Plugin.IsOn ? "включено" : "выключено") +
                ", " + (st != null && st.Editing ? "замок открыт" : "замок закрыт"));
        }
    }
}
