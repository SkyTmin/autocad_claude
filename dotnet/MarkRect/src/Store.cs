using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;

namespace MarkRect
{
    /// <summary>Одна рамка: прямоугольник в листе (Paper) или в модели.</summary>
    internal sealed class Mark
    {
        public string Id;
        public bool Paper;
        public double X1, Y1, X2, Y2;

        public static Mark Make(string id, bool paper, double ax, double ay, double bx, double by)
        {
            return new Mark
            {
                Id = id, Paper = paper,
                X1 = Math.Min(ax, bx), Y1 = Math.Min(ay, by),
                X2 = Math.Max(ax, bx), Y2 = Math.Max(ay, by)
            };
        }

        public double Area => (X2 - X1) * (Y2 - Y1);
    }

    /// <summary>
    /// Всё, что хранится вне чертежа, в папке %APPDATA%\MarkRect:
    ///   marks.txt    - координаты рамок (общие для всех чертежей);
    ///   status.txt   - какие рамки зелёные, по каждому чертежу и листу;
    ///   settings.txt - включено / выключено.
    /// </summary>
    internal static class Store
    {
        private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
        private static readonly Encoding Utf8 = new UTF8Encoding(false);

        public static string Dir =>
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "MarkRect");

        public static string MarksFile => Path.Combine(Dir, "marks.txt");
        public static string StatusFile => Path.Combine(Dir, "status.txt");
        private static string SettingsFile => Path.Combine(Dir, "settings.txt");

        private static void EnsureDir()
        {
            if (!Directory.Exists(Dir)) Directory.CreateDirectory(Dir);
        }

        // ---------------- рамки ----------------

        public static List<Mark> ReadMarks()
        {
            var res = new List<Mark>();
            if (!File.Exists(MarksFile)) return res;
            foreach (var raw in File.ReadAllLines(MarksFile, Utf8))
            {
                var l = raw.Trim();
                if (l.Length == 0 || l.StartsWith("#")) continue;
                var p = l.Split(';');
                if (p.Length != 6) continue;
                var sp = p[1].Trim().ToUpperInvariant();
                if (sp != "P" && sp != "M") continue;
                double a, b, c, d;
                if (!double.TryParse(p[2], NumberStyles.Float, Inv, out a) ||
                    !double.TryParse(p[3], NumberStyles.Float, Inv, out b) ||
                    !double.TryParse(p[4], NumberStyles.Float, Inv, out c) ||
                    !double.TryParse(p[5], NumberStyles.Float, Inv, out d)) continue;
                res.Add(Mark.Make(p[0].Trim(), sp == "P", a, b, c, d));
            }
            return res;
        }

        public static void WriteMarks(IEnumerable<Mark> marks)
        {
            EnsureDir();
            var sb = new StringBuilder();
            sb.AppendLine("# MarkRect: id;space(P=layout,M=model);x1;y1;x2;y2");
            foreach (var m in marks)
            {
                sb.Append(m.Id).Append(';').Append(m.Paper ? "P" : "M")
                  .Append(';').Append(m.X1.ToString("R", Inv))
                  .Append(';').Append(m.Y1.ToString("R", Inv))
                  .Append(';').Append(m.X2.ToString("R", Inv))
                  .Append(';').Append(m.Y2.ToString("R", Inv))
                  .AppendLine();
            }
            File.WriteAllText(MarksFile, sb.ToString(), Utf8);
        }

        public static string NextId(IEnumerable<Mark> marks)
        {
            int max = 0;
            foreach (var m in marks)
            {
                int n;
                if (int.TryParse(m.Id, out n) && n > max) max = n;
            }
            return (max + 1).ToString(Inv);
        }

        // ---------------- статусы ----------------
        // Строка: КЛЮЧ_ЧЕРТЕЖА|ЛИСТ|id  -> эта рамка на этом листе зелёная

        private static List<string[]> ReadStatus()
        {
            var res = new List<string[]>();
            if (!File.Exists(StatusFile)) return res;
            foreach (var l in File.ReadAllLines(StatusFile, Utf8))
            {
                var p = l.Split('|');
                if (p.Length == 3) res.Add(p);
            }
            return res;
        }

        private static void WriteStatus(IEnumerable<string[]> lines)
        {
            EnsureDir();
            File.WriteAllLines(StatusFile, lines.Select(p => string.Join("|", p)), Utf8);
        }

        public static HashSet<string> Greens(string docKey)
        {
            var set = new HashSet<string>();
            foreach (var p in ReadStatus())
                if (p[0] == docKey) set.Add(p[1] + "|" + p[2]);
            return set;
        }

        public static void SetGreen(string docKey, string tab, string id, bool green)
        {
            var all = ReadStatus()
                .Where(p => !(p[0] == docKey && p[1] == tab && p[2] == id))
                .ToList();
            if (green) all.Add(new[] { docKey, tab, id });
            WriteStatus(all);
        }

        public static void ClearDoc(string docKey)
        {
            WriteStatus(ReadStatus().Where(p => p[0] != docKey).ToList());
        }

        /// <summary>«Сохранить как»: статусы переезжают на новое имя файла.</summary>
        public static void Migrate(string oldKey, string newKey)
        {
            if (string.IsNullOrEmpty(oldKey) || string.IsNullOrEmpty(newKey) || oldKey == newKey) return;
            var all = ReadStatus();
            var moved = all.Where(p => p[0] == oldKey).Select(p => new[] { newKey, p[1], p[2] }).ToList();
            var rest = all.Where(p => p[0] != newKey);
            if (oldKey.StartsWith("*NEW*")) rest = rest.Where(p => p[0] != oldKey);
            WriteStatus(rest.Concat(moved).ToList());
        }

        // ---------------- вкл / выкл ----------------

        public static bool On
        {
            get
            {
                try
                {
                    if (!File.Exists(SettingsFile)) return true;
                    foreach (var l in File.ReadAllLines(SettingsFile, Utf8))
                        if (l.Trim() == "on=0") return false;
                    return true;
                }
                catch { return true; }
            }
            set
            {
                EnsureDir();
                File.WriteAllText(SettingsFile, value ? "on=1" : "on=0", Utf8);
            }
        }
    }
}
