using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using CodeWalker.GameFiles;

static class RpfBridge
{
    static int Main(string[] args)
    {
        try
        {
            if (args.Length < 2) return Usage();
            var cmd = args[0].Trim().ToLowerInvariant();
            var rpfPath = Path.GetFullPath(args[1]);
            if (!File.Exists(rpfPath)) throw new Exception("RPF not found: " + rpfPath);

            var game = args.Length > 2 && !string.IsNullOrWhiteSpace(args[2])
                ? Path.GetFullPath(args[2])
                : GuessGame(rpfPath);
            if (!File.Exists(Path.Combine(game, "GTA5_Enhanced.exe")))
                throw new Exception("GTA5_Enhanced.exe not found in " + game);

            GTA5Keys.LoadFromPath(game, true, null);
            var rpf = Open(rpfPath);

            switch (cmd)
            {
                case "status":
                    return Status(rpf);
                case "ensure-open":
                    return EnsureOpen(rpf);
                case "dlclist-list":
                    return ListDlclist(rpf);
                case "dlclist-add":
                    return EditDlclist(rpf, args.Skip(3), add: true);
                case "dlclist-remove":
                    return EditDlclist(rpf, args.Skip(3), add: false);
                case "put":
                    return Put(rpf, args);
                case "remove":
                    return Remove(rpf, args);
                case "has":
                    return Has(rpf, args);
                default:
                    return Usage();
            }
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine("ERROR " + ex.Message);
            return 1;
        }
    }

    static int Usage()
    {
        Console.Error.WriteLine("Commands:");
        Console.Error.WriteLine("  status <rpf> <game>");
        Console.Error.WriteLine("  ensure-open <rpf> <game>");
        Console.Error.WriteLine("  dlclist-list <rpf> <game>");
        Console.Error.WriteLine("  dlclist-add <rpf> <game> <pack> [pack...]");
        Console.Error.WriteLine("  dlclist-remove <rpf> <game> <pack> [pack...]");
        Console.Error.WriteLine("  put <rpf> <game> <internal-path> <source-file>");
        Console.Error.WriteLine("  remove <rpf> <game> <internal-path>");
        Console.Error.WriteLine("  has <rpf> <game> <internal-path>");
        return 2;
    }

    static string GuessGame(string rpfPath)
    {
        var update = Path.GetDirectoryName(rpfPath);
        var mods = Path.GetDirectoryName(update);
        return Path.GetDirectoryName(mods) ?? "";
    }

    static RpfFile Open(string path)
    {
        var name = Path.GetFileName(path);
        var rpf = new RpfFile(path, name);
        rpf.ScanStructure(_ => { }, e => Console.Error.WriteLine("SCAN " + e));
        if (rpf.LastException != null) throw new Exception("RPF scan failed: " + rpf.LastException.Message);
        return rpf;
    }

    static int Status(RpfFile rpf)
    {
        Console.WriteLine("ENC=" + rpf.Encryption);
        Console.WriteLine("ENTRIES=" + (rpf.AllEntries?.Count ?? 0));
        Console.WriteLine("DLC=" + (FindFile(rpf, @"common\data\dlclist.xml") != null ? "YES" : "NO"));
        return 0;
    }

    static int EnsureOpen(RpfFile rpf)
    {
        if (rpf.Encryption != RpfEncryption.OPEN)
        {
            RpfFile.SetEncryptionType(rpf, RpfEncryption.OPEN);
            Console.WriteLine("CONVERTED=OPEN");
        }
        else Console.WriteLine("ALREADY=OPEN");
        return 0;
    }

    static RpfFileEntry FindFile(RpfFile rpf, string rel)
    {
        rel = Normalize(rel);
        return rpf.AllEntries?.OfType<RpfFileEntry>()
            .FirstOrDefault(e => ReferenceEquals(e.File, rpf) && Normalize(e.Path).Equals(rel, StringComparison.OrdinalIgnoreCase));
    }

    static RpfDirectoryEntry FindDir(RpfFile rpf, string rel)
    {
        rel = Normalize(rel);
        return rpf.AllEntries?.OfType<RpfDirectoryEntry>()
            .FirstOrDefault(e => ReferenceEquals(e.File, rpf) && Normalize(e.Path).Equals(rel, StringComparison.OrdinalIgnoreCase));
    }

    static string Normalize(string path)
    {
        var p = (path ?? "").Replace('/', '\\').Trim('\\');
        var slash = p.IndexOf('\\');
        if (slash > 0 && p.Substring(0, slash).EndsWith(".rpf", StringComparison.OrdinalIgnoreCase))
            p = p.Substring(slash + 1);
        return p;
    }

    static string Esc(string s) => Regex.Escape(s);

    static int EditDlclist(RpfFile rpf, IEnumerable<string> names, bool add)
    {
        var packs = names.Select(n => n.Trim().ToLowerInvariant()).Where(n => n.Length > 0).Distinct().ToArray();
        if (packs.Length == 0) throw new Exception("No pack names given.");
        var entry = FindFile(rpf, @"common\data\dlclist.xml");
        if (entry == null) throw new Exception("common\\data\\dlclist.xml is missing in " + rpf.Name);
        if (rpf.Encryption != RpfEncryption.OPEN) RpfFile.SetEncryptionType(rpf, RpfEncryption.OPEN);

        var doc = new XmlDocument { PreserveWhitespace = true };
        doc.LoadXml(Encoding.UTF8.GetString(rpf.ExtractFile(entry)));
        var paths = doc.SelectSingleNode("/SMandatoryPacksData/Paths") ?? doc.SelectSingleNode("//Paths");
        if (paths == null) throw new Exception("dlclist.xml has no Paths node.");

        var changed = 0;
        foreach (var pack in packs)
        {
            var existing = paths.ChildNodes.OfType<XmlElement>()
                .Where(x => Regex.IsMatch(x.InnerText ?? "", @"(?i)^\s*dlcpacks:[/\\]" + Esc(pack) + @"[/\\]?\s*$"))
                .ToList();
            if (add)
            {
                if (existing.Count > 0) continue;
                var item = doc.CreateElement("Item");
                item.InnerText = "dlcpacks:/" + pack + "/";
                paths.AppendChild(item);
                changed++;
            }
            else
            {
                foreach (var item in existing)
                {
                    paths.RemoveChild(item);
                    changed++;
                }
            }
        }

        if (changed == 0)
        {
            Console.WriteLine("UNCHANGED");
            return 0;
        }

        using var ms = new MemoryStream();
        var settings = new XmlWriterSettings
        {
            Encoding = new UTF8Encoding(false),
            Indent = true,
            IndentChars = "\t",
            OmitXmlDeclaration = false
        };
        using (var writer = XmlWriter.Create(ms, settings)) doc.Save(writer);
        RpfFile.CreateFile(entry.Parent, "dlclist.xml", ms.ToArray());
        Console.WriteLine("CHANGED=" + changed);
        return 0;
    }

    static int ListDlclist(RpfFile rpf)
    {
        var entry = FindFile(rpf, @"common\data\dlclist.xml");
        if (entry == null) throw new Exception("common\\data\\dlclist.xml is missing.");
        var text = Encoding.UTF8.GetString(rpf.ExtractFile(entry));
        foreach (Match m in Regex.Matches(text, @"(?i)<Item>\s*dlcpacks:[/\\]([^/\\<\s]+)"))
            Console.WriteLine(m.Groups[1].Value.ToLowerInvariant());
        return 0;
    }

    static RpfDirectoryEntry EnsureDirectory(RpfFile rpf, string rel)
    {
        var current = rpf.Root;
        foreach (var part in Normalize(rel).Split('\\', StringSplitOptions.RemoveEmptyEntries))
        {
            var next = current.Directories?.FirstOrDefault(d => d.NameLower.Equals(part, StringComparison.OrdinalIgnoreCase));
            if (next == null) next = RpfFile.CreateDirectory(current, part);
            current = next;
        }
        return current;
    }

    static int Put(RpfFile rpf, string[] args)
    {
        if (args.Length < 5) return Usage();
        var internalPath = Normalize(args[3]);
        var source = Path.GetFullPath(args[4]);
        if (!File.Exists(source)) throw new Exception("Source file not found: " + source);
        if (rpf.Encryption != RpfEncryption.OPEN) RpfFile.SetEncryptionType(rpf, RpfEncryption.OPEN);

        var dirRel = Path.GetDirectoryName(internalPath) ?? "";
        var name = Path.GetFileName(internalPath);
        var dir = EnsureDirectory(rpf, dirRel);
        RpfFile.CreateFile(dir, name, File.ReadAllBytes(source));
        Console.WriteLine("PUT=" + internalPath);
        return 0;
    }

    static int Remove(RpfFile rpf, string[] args)
    {
        if (args.Length < 4) return Usage();
        var entry = FindFile(rpf, args[3]);
        if (entry == null) { Console.WriteLine("MISSING"); return 0; }
        if (rpf.Encryption != RpfEncryption.OPEN) RpfFile.SetEncryptionType(rpf, RpfEncryption.OPEN);
        RpfFile.DeleteEntry(entry);
        Console.WriteLine("REMOVED=" + Normalize(args[3]));
        return 0;
    }

    static int Has(RpfFile rpf, string[] args)
    {
        if (args.Length < 4) return Usage();
        Console.WriteLine(FindFile(rpf, args[3]) != null ? "YES" : "NO");
        return 0;
    }
}
