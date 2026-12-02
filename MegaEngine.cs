// MEGA Easy Downloader - download engine.
// Reads public MEGA file and folder links, downloads with many connections at once,
// decrypts on the fly (AES-CTR), resumes after any crash, and checks the finished
// file with MEGA's own checksum (MAC). Plain C# 5, compiled by PowerShell at start.
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace EasyMega
{
    public class MegaException : Exception
    {
        public int Code;
        public MegaException(int code, string msg) : base(msg) { Code = code; }
    }

    public class QuotaException : Exception
    {
        public QuotaException() : base("MEGA transfer quota reached (509)") { }
    }

    public class MegaNode
    {
        public string Handle, Parent, Name, RelPath;
        public int Type;                // 0 file, 1 folder
        public long Size;
        public byte[] Key, Iv, MetaMac; // file: 16-byte AES key, 8-byte nonce, 8-byte checksum
    }

    public class MegaLink
    {
        public bool IsFolder;
        public string Id, SubId;
        public byte[] Key;

        public static MegaLink Parse(string url)
        {
            url = (url ?? "").Trim();
            var l = new MegaLink();
            // new style: https://mega.nz/folder/ID#KEY[/folder/SUB | /file/SUB]  or  https://mega.nz/file/ID#KEY
            int f = url.IndexOf("/folder/"), fi = url.IndexOf("/file/"), h = url.IndexOf('#');
            if (h > 0 && (f > 0 && f < h || fi > 0 && fi < h))
            {
                l.IsFolder = f > 0 && f < h;
                int s = (l.IsFolder ? f + 8 : fi + 6);
                l.Id = url.Substring(s, h - s).Trim('/');
                string rest = url.Substring(h + 1);
                int slash = rest.IndexOf('/');
                string key = slash >= 0 ? rest.Substring(0, slash) : rest;
                if (slash >= 0)
                {
                    string[] parts = rest.Substring(slash + 1).Split('/');
                    if (parts.Length >= 2) l.SubId = parts[1].Split('?')[0];
                }
                l.Key = Crypto.B64(key.Split('?')[0]);
            }
            else if (url.Contains("#F!") || url.Contains("#!"))
            {
                // old style: #F!ID!KEY  or  #!ID!KEY
                l.IsFolder = url.Contains("#F!");
                string rest = url.Substring(url.IndexOf(l.IsFolder ? "#F!" : "#!") + (l.IsFolder ? 3 : 2));
                string[] p = rest.Split('!');
                l.Id = p[0];
                if (p.Length < 2) throw new MegaException(-2, "The link has no key (the part after #).");
                string key = p[1];
                int at = key.IndexOf('@'); if (at > 0) { l.SubId = key.Substring(at + 1); key = key.Substring(0, at); }
                l.Key = Crypto.B64(key);
            }
            else throw new MegaException(-2, "This is not a MEGA file or folder link (it needs the part after #).");
            if (l.IsFolder && l.Key.Length != 16 || !l.IsFolder && l.Key.Length != 32)
                throw new MegaException(-2, "The key in the link is cut off. Copy the whole link again.");
            return l;
        }
    }

    public static class Crypto
    {
        public static byte[] B64(string s)
        {
            s = s.Replace('-', '+').Replace('_', '/').Replace(",", "").Trim();
            switch (s.Length % 4) { case 2: s += "=="; break; case 3: s += "="; break; case 1: s = s.Substring(0, s.Length - 1); break; }
            return Convert.FromBase64String(s);
        }
        static Aes NewAes(byte[] key, CipherMode mode, byte[] iv)
        {
            var a = new AesCryptoServiceProvider();
            a.Key = key; a.Mode = mode; a.Padding = PaddingMode.None; a.IV = iv ?? new byte[16];
            return a;
        }
        public static byte[] EcbDecrypt(byte[] key, byte[] data)
        {
            using (var a = NewAes(key, CipherMode.ECB, null)) using (var t = a.CreateDecryptor()) return t.TransformFinalBlock(data, 0, data.Length);
        }
        public static byte[] EcbEncrypt(byte[] key, byte[] data)
        {
            using (var a = NewAes(key, CipherMode.ECB, null)) using (var t = a.CreateEncryptor()) return t.TransformFinalBlock(data, 0, data.Length);
        }
        public static byte[] CbcDecrypt(byte[] key, byte[] data)
        {
            using (var a = NewAes(key, CipherMode.CBC, null)) using (var t = a.CreateDecryptor()) return t.TransformFinalBlock(data, 0, data.Length);
        }

        // AES-CTR: counter block = 8-byte nonce + big-endian block number (offset / 16).
        public static void Ctr(byte[] key, byte[] iv, long offset, byte[] buf, int len)
        {
            int blocks = (len + 15) / 16;
            byte[] ctr = new byte[blocks * 16];
            ulong c = (ulong)(offset / 16);
            for (int b = 0; b < blocks; b++)
            {
                int o = b * 16;
                Buffer.BlockCopy(iv, 0, ctr, o, 8);
                ulong v = c + (ulong)b;
                for (int i = 7; i >= 0; i--) { ctr[o + 8 + i] = (byte)v; v >>= 8; }
            }
            byte[] ks = EcbEncrypt(key, ctr);
            for (int i = 0; i < len; i++) buf[i] ^= ks[i];
        }

        // MEGA's checksum of one chunk: AES-CBC-MAC with IV = nonce||nonce, data zero-padded.
        public static byte[] ChunkMac(byte[] key, byte[] iv, byte[] data, int len)
        {
            int padded = (len + 15) / 16 * 16;
            if (padded == 0) padded = 16;
            byte[] d = data;
            if (padded != len || data.Length != padded) { d = new byte[padded]; Buffer.BlockCopy(data, 0, d, 0, len); }
            byte[] init = new byte[16];
            Buffer.BlockCopy(iv, 0, init, 0, 8); Buffer.BlockCopy(iv, 0, init, 8, 8);
            using (var a = NewAes(key, CipherMode.CBC, init)) using (var t = a.CreateEncryptor())
            {
                byte[] o = t.TransformFinalBlock(d, 0, padded);
                byte[] mac = new byte[16];
                Buffer.BlockCopy(o, padded - 16, mac, 0, 16);
                return mac;
            }
        }
    }

    public class Api
    {
        static readonly Random Rnd = new Random();
        long seq = Rnd.Next(1, int.MaxValue);
        public string FolderId;
        public Action<string> Log = delegate { };
        readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };

        static bool Retryable(int c) { return c == -3 || c == -4 || c == -6 || c == -18; }

        public object Call(Dictionary<string, object> req)
        {
            string body = json.Serialize(new object[] { req });
            int wait = 1000;
            for (int attempt = 0; ; attempt++)
            {
                string url = "https://g.api.mega.co.nz/cs?id=" + (seq++) + (FolderId != null ? "&n=" + FolderId : "");
                string resp;
                try
                {
                    var wr = (HttpWebRequest)WebRequest.Create(url);
                    wr.Method = "POST"; wr.ContentType = "application/json"; wr.Timeout = 60000; wr.ReadWriteTimeout = 120000;
                    wr.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
                    byte[] bytes = Encoding.UTF8.GetBytes(body);
                    wr.ContentLength = bytes.Length;
                    using (var s = wr.GetRequestStream()) s.Write(bytes, 0, bytes.Length);
                    using (var r = (HttpWebResponse)wr.GetResponse()) using (var sr = new StreamReader(r.GetResponseStream())) resp = sr.ReadToEnd();
                }
                catch (WebException ex)
                {
                    if (attempt >= 8) throw;
                    Log("MEGA API not reachable (" + ex.Message + "), retrying");
                    Thread.Sleep(wait); wait = Math.Min(wait * 2, 30000); continue;
                }
                object o = json.DeserializeObject(resp);
                int code = 0;
                if (o is int) code = (int)o;
                object[] arr = o as object[];
                if (code == 0 && arr != null && arr.Length > 0 && arr[0] is int) code = (int)arr[0];
                if (code < 0)
                {
                    if (Retryable(code) && attempt < 8) { Thread.Sleep(wait); wait = Math.Min(wait * 2, 30000); continue; }
                    if (code == -17) throw new QuotaException();
                    throw new MegaException(code, Describe(code));
                }
                if (arr == null || arr.Length == 0) throw new MegaException(0, "MEGA sent an empty answer.");
                return arr[0];
            }
        }

        public static string Describe(int c)
        {
            switch (c)
            {
                case -2: return "MEGA did not accept the link.";
                case -9: return "This file or folder does not exist any more (deleted, or the link is wrong).";
                case -11: return "No access. The link may be private or expired.";
                case -16: return "MEGA blocked this file or folder (taken down).";
                case -17: return "MEGA transfer quota reached.";
                default: return "MEGA error " + c + ".";
            }
        }
    }

    public class Engine
    {
        // ------- read by the window -------
        public volatile string State = "idle";   // idle listing downloading quota verifying done error stopped
        public volatile string Message = "";
        public volatile string CurrentFile = "";
        public long TotalBytes, DoneBytes, NetBytes;  // NetBytes = bytes received this run (for speed)
        public int FilesTotal, FilesDone;
        public long CurrentSize;
        public volatile bool Fatal;      // true = pressing Download again will not help (link dead, file broken)
        public DateTime QuotaSince = DateTime.MinValue;
        // ------- settings -------
        public int Workers = 16;
        public string LogPath, StatusPath;

        volatile bool stop;
        Thread thread;
        long quotaUntilTicks;
        long lastSuccessTicks;          // when any connection last finished a chunk
        readonly object logLock = new object();
        DateTime lastQuotaLog = DateTime.MinValue;

        public bool IsRunning { get { return thread != null && thread.IsAlive; } }
        public void Stop() { stop = true; }

        public void Log(string m)
        {
            if (LogPath == null) return;
            lock (logLock)
            {
                try { File.AppendAllText(LogPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "  " + m + Environment.NewLine); } catch { }
            }
        }

        void Status()
        {
            if (StatusPath == null) return;
            try
            {
                File.WriteAllText(StatusPath, State + "|" + DateTimeOffset.UtcNow.ToUnixTimeSeconds() + "|" + Interlocked.Read(ref DoneBytes) + "|" + TotalBytes);
            }
            catch { }
        }

        public void Start(string link, string outDir)
        {
            stop = false; Fatal = false;
            State = "listing"; Message = ""; DoneBytes = 0; NetBytes = 0; TotalBytes = 0; FilesDone = 0; FilesTotal = 0;
            thread = new Thread(() => Run(link, outDir));
            thread.IsBackground = true;
            thread.Start();
        }

        static Engine()
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            ServicePointManager.DefaultConnectionLimit = 256;
            ServicePointManager.Expect100Continue = false;
        }

        // ---------------- listing ----------------
        static string Clean(string n)
        {
            if (string.IsNullOrEmpty(n)) return "unnamed";
            foreach (char c in Path.GetInvalidFileNameChars()) n = n.Replace(c, '_');
            n = n.Trim().TrimEnd('.');
            return n.Length == 0 ? "unnamed" : n;
        }

        static string DecodeName(string a, byte[] key)
        {
            try
            {
                byte[] b = Crypto.CbcDecrypt(key, Crypto.B64(a));
                string s = Encoding.UTF8.GetString(b).TrimEnd('\0');
                if (!s.StartsWith("MEGA{")) return null;
                string js = s.Substring(4, s.LastIndexOf('}') - 3);
                var d = new JavaScriptSerializer().DeserializeObject(js) as Dictionary<string, object>;
                object n;
                return d != null && d.TryGetValue("n", out n) ? n as string : null;
            }
            catch { return null; }
        }

        static void SetFileKey(MegaNode n, byte[] k)
        {
            n.Key = new byte[16];
            for (int i = 0; i < 16; i++) n.Key[i] = (byte)(k[i] ^ k[i + 16]);
            n.Iv = new byte[8]; Buffer.BlockCopy(k, 16, n.Iv, 0, 8);
            n.MetaMac = new byte[8]; Buffer.BlockCopy(k, 24, n.MetaMac, 0, 8);
        }

        public static List<MegaNode> List(Api api, MegaLink link)
        {
            var files = new List<MegaNode>();
            if (!link.IsFolder)
            {
                var r = (Dictionary<string, object>)api.Call(new Dictionary<string, object> { { "a", "g" }, { "p", link.Id } });
                var n = new MegaNode { Handle = link.Id, Type = 0, Size = Convert.ToInt64(r["s"]) };
                SetFileKey(n, link.Key);
                n.Name = Clean(DecodeName((string)r["at"], n.Key));
                n.RelPath = n.Name;
                files.Add(n);
                return files;
            }
            api.FolderId = link.Id;
            var res = (Dictionary<string, object>)api.Call(new Dictionary<string, object> { { "a", "f" }, { "c", 1 }, { "r", 1 }, { "ca", 1 } });
            var nodes = new Dictionary<string, MegaNode>();
            foreach (object o in (object[])res["f"])
            {
                var d = (Dictionary<string, object>)o;
                int t = Convert.ToInt32(d["t"]);
                if (t != 0 && t != 1) continue;
                var n = new MegaNode { Handle = (string)d["h"], Parent = d.ContainsKey("p") ? (string)d["p"] : null, Type = t };
                string ks = d.ContainsKey("k") ? (string)d["k"] : null;
                if (ks == null) continue;
                int colon = ks.IndexOf(':'); if (colon >= 0) ks = ks.Substring(colon + 1);
                int sl = ks.IndexOf('/'); if (sl >= 0) ks = ks.Substring(0, sl);
                byte[] raw;
                try { raw = Crypto.EcbDecrypt(link.Key, Crypto.B64(ks)); } catch { continue; }
                if (t == 0)
                {
                    if (raw.Length < 32) continue;
                    SetFileKey(n, raw);
                    n.Size = d.ContainsKey("s") ? Convert.ToInt64(d["s"]) : 0;
                    n.Name = Clean(DecodeName((string)d["a"], n.Key));
                }
                else
                {
                    if (raw.Length < 16) continue;
                    n.Key = new byte[16]; Buffer.BlockCopy(raw, 0, n.Key, 0, 16);
                    n.Name = Clean(DecodeName((string)d["a"], n.Key));
                }
                nodes[n.Handle] = n;
            }
            MegaNode start = null;
            if (link.SubId != null && nodes.ContainsKey(link.SubId)) start = nodes[link.SubId];
            if (start == null) foreach (var n in nodes.Values) if (n.Type == 1 && (n.Parent == null || !nodes.ContainsKey(n.Parent))) { start = n; break; }
            if (start == null) throw new MegaException(-9, "The folder is empty or the key is wrong.");
            if (start.Type == 0) { start.RelPath = start.Name; files.Add(start); return files; }
            foreach (var n in nodes.Values)
            {
                if (n.Type != 0) continue;
                var parts = new List<string> { n.Name };
                string p = n.Parent; bool under = false; int guard = 0;
                while (p != null && nodes.ContainsKey(p) && guard++ < 200)
                {
                    parts.Insert(0, nodes[p].Name);
                    if (p == start.Handle) { under = true; break; }
                    p = nodes[p].Parent;
                }
                if (!under) continue;
                n.RelPath = string.Join("\\", parts.ToArray());
                files.Add(n);
            }
            files.Sort((x, y) => string.CompareOrdinal(x.RelPath, y.RelPath));
            return files;
        }

        // ---------------- chunks (MEGA's own layout: 128 KB, 256 KB ... 1 MB, then 1 MB each) ----------------
        public static void Chunks(long size, List<long> off, List<int> len)
        {
            long p = 0; int i = 1;
            while (p < size)
            {
                int cs = i <= 8 ? i * 131072 : 1048576;
                if (p + cs > size) cs = (int)(size - p);
                off.Add(p); len.Add(cs); p += cs; i++;
            }
        }

        static string StatePath(string file) { return file + ".emdl"; }

        static bool[] LoadState(string file, long size, int count, Action<string> log)
        {
            string sp = StatePath(file);
            try
            {
                if (File.Exists(sp))
                {
                    using (var br = new BinaryReader(File.OpenRead(sp)))
                    {
                        if (new string(br.ReadChars(5)) != "EMDL1") throw new Exception("bad state file");
                        long s = br.ReadInt64(); int n = br.ReadInt32();
                        if (s != size || n != count) throw new Exception("state is for another file size");
                        byte[] bits = br.ReadBytes((n + 7) / 8);
                        var done = new bool[n];
                        for (int i = 0; i < n; i++) done[i] = (bits[i >> 3] & (1 << (i & 7))) != 0;
                        return done;
                    }
                }
            }
            catch (Exception ex) { log("could not read " + sp + ": " + ex.Message); }
            // Take over a download that kiwi-dl started: its .mbstate lists finished chunks with the same layout.
            string mb = file + ".mbstate";
            try
            {
                if (File.Exists(mb))
                {
                    string txt;
                    using (var fs = new FileStream(mb, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var sr = new StreamReader(fs)) txt = sr.ReadToEnd();
                    var d = new JavaScriptSerializer { MaxJsonLength = int.MaxValue }.DeserializeObject(txt) as Dictionary<string, object>;
                    if (d != null && Convert.ToInt64(d["total_size"]) == size)
                    {
                        var done = new bool[count]; int k = 0;
                        foreach (object o in (object[])d["completed_chunks"])
                        {
                            int i = Convert.ToInt32(o);
                            if (i >= 0 && i < count && !done[i]) { done[i] = true; k++; }
                        }
                        log("took over " + k + " finished chunks from kiwi-dl's resume file");
                        return done;
                    }
                }
            }
            catch (Exception ex) { log("could not read " + mb + ": " + ex.Message); }
            return null;
        }

        static void SaveState(string file, long size, bool[] done)
        {
            string sp = StatePath(file), tmp = sp + ".tmp";
            byte[] bits = new byte[(done.Length + 7) / 8];
            for (int i = 0; i < done.Length; i++) if (done[i]) bits[i >> 3] |= (byte)(1 << (i & 7));
            using (var bw = new BinaryWriter(File.Create(tmp)))
            {
                bw.Write("EMDL1".ToCharArray()); bw.Write(size); bw.Write(done.Length); bw.Write(bits);
            }
            if (File.Exists(sp)) File.Replace(tmp, sp, null); else File.Move(tmp, sp);
        }

        static void DeleteStates(string file)
        {
            foreach (string s in new[] { ".emdl", ".emdl.tmp", ".mbstate", ".mbclaim", ".mbstate.lock" })
                try { if (File.Exists(file + s)) File.Delete(file + s); } catch { }
        }

        static bool HasState(string file)
        {
            return File.Exists(file + ".emdl") || File.Exists(file + ".mbstate");
        }

        // ---------------- main ----------------
        void Run(string linkText, string outDir)
        {
            try
            {
                var api = new Api(); api.Log = Log;
                var link = MegaLink.Parse(linkText);
                Log("listing " + (link.IsFolder ? "folder " : "file ") + link.Id);
                var files = List(api, link);
                FilesTotal = files.Count;
                long total = 0; foreach (var f in files) total += f.Size;
                TotalBytes = total;
                Log("found " + files.Count + " file(s), " + total + " bytes");
                State = "downloading";
                foreach (var f in files)
                {
                    if (stop) break;
                    string path = Path.Combine(outDir, f.RelPath);
                    if (File.Exists(path) && new FileInfo(path).Length == f.Size && !HasState(path))
                    {
                        Interlocked.Add(ref DoneBytes, f.Size); FilesDone++;
                        Log("already finished: " + f.RelPath);
                        continue;
                    }
                    CurrentFile = f.RelPath;
                    if (!DownloadFile(api, link, f, path)) break;
                    FilesDone++;
                }
                CurrentFile = "";
                if (stop) { State = "stopped"; Log("stopped"); }
                else if (State != "error") { State = "done"; Log("all done"); }
            }
            catch (Exception ex)
            {
                var me = ex as MegaException;
                Fatal = me != null && (me.Code == -2 || me.Code == -9 || me.Code == -11 || me.Code == -16);
                Message = me != null ? ex.Message : "Error: " + ex.Message;
                State = "error";
                Log("ERROR " + ex);
            }
            Status();
        }

        bool DownloadFile(Api api, MegaLink link, MegaNode node, string path)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            CurrentSize = node.Size;
            var off = new List<long>(); var len = new List<int>();
            Chunks(node.Size, off, len);
            int n = off.Count;
            bool[] done = null;
            if (File.Exists(path)) done = LoadState(path, node.Size, n, Log);
            if (done == null) { done = new bool[n]; DeleteStates(path); if (File.Exists(path)) File.Delete(path); }
            long have = 0; var queue = new Queue<int>();
            for (int i = 0; i < n; i++) { if (done[i]) have += len[i]; else queue.Enqueue(i); }
            Interlocked.Add(ref DoneBytes, have);
            Log("file " + node.RelPath + ": " + node.Size + " bytes, " + (n - queue.Count) + "/" + n + " chunks already here");

            string url = null; bool urlStale = true; object urlLock = new object();
            Func<string> getUrl = () =>
            {
                lock (urlLock)
                {
                    if (!urlStale && url != null) return url;
                    var req = new Dictionary<string, object> { { "a", "g" }, { "g", 1 }, { "ssl", 2 } };
                    if (link.IsFolder) req["n"] = node.Handle; else req["p"] = link.Id;
                    var r = (Dictionary<string, object>)api.Call(req);
                    object e;
                    if (r.TryGetValue("e", out e) && Convert.ToInt32(e) < 0)
                    {
                        int c = Convert.ToInt32(e);
                        if (c == -17) throw new QuotaException();
                        throw new MegaException(c, Api.Describe(c));
                    }
                    object g = r["g"];
                    url = g is object[] ? (string)((object[])g)[0] : (string)g;
                    urlStale = false;
                    return url;
                }
            };

            bool fatal = false; string fatalMsg = null;
            int dirty = 0;
            using (var fs = new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.ReadWrite))
            {
                if (fs.Length != node.Size) fs.SetLength(node.Size);
                var threads = new List<Thread>();
                int workers = Math.Max(1, Math.Min(Workers, queue.Count));
                for (int w = 0; w < workers; w++)
                {
                    var t = new Thread(() =>
                    {
                        int backoff = 1000;
                        while (!stop && !fatal)
                        {
                            int idx;
                            lock (queue) { if (queue.Count == 0) return; idx = queue.Dequeue(); }
                            while (!stop && DateTime.UtcNow.Ticks < Interlocked.Read(ref quotaUntilTicks)) Thread.Sleep(500);
                            if (stop) { lock (queue) queue.Enqueue(idx); return; }
                            try
                            {
                                string u = getUrl();
                                byte[] buf = Fetch(u, off[idx], len[idx]);
                                Interlocked.Add(ref NetBytes, buf.Length);
                                Crypto.Ctr(node.Key, node.Iv, off[idx], buf, len[idx]);
                                lock (fs) { fs.Seek(off[idx], SeekOrigin.Begin); fs.Write(buf, 0, len[idx]); }
                                lock (done) done[idx] = true;
                                Interlocked.Add(ref DoneBytes, len[idx]);
                                Interlocked.Exchange(ref dirty, 1);
                                Interlocked.Exchange(ref lastSuccessTicks, DateTime.UtcNow.Ticks);
                                backoff = 1000;
                                if (State == "quota") { State = "downloading"; QuotaSince = DateTime.MinValue; Log("download moving again"); }
                            }
                            catch (QuotaException)
                            {
                                lock (queue) queue.Enqueue(idx);
                                // Other connections still finished chunks in the last 15 s: MEGA only refused this one.
                                // Let just this connection rest a little instead of pausing everything.
                                if (DateTime.UtcNow.Ticks - Interlocked.Read(ref lastSuccessTicks) < TimeSpan.FromSeconds(15).Ticks)
                                {
                                    Thread.Sleep(5000);
                                    continue;
                                }
                                Interlocked.Exchange(ref quotaUntilTicks, DateTime.UtcNow.AddSeconds(30).Ticks);
                                lock (urlLock) urlStale = true;
                                if (State != "quota") { State = "quota"; QuotaSince = DateTime.Now; }
                                if ((DateTime.Now - lastQuotaLog).TotalSeconds > 20) { lastQuotaLog = DateTime.Now; Log("Still waiting for MEGA's transfer quota (509); retrying in 30s"); }
                            }
                            catch (MegaException ex)
                            {
                                lock (queue) queue.Enqueue(idx);
                                if (ex.Code == -9 || ex.Code == -11 || ex.Code == -16) { fatal = true; fatalMsg = ex.Message; return; }
                                Log("MEGA said: " + ex.Message + "; retrying");
                                Thread.Sleep(backoff); backoff = Math.Min(backoff * 2, 30000);
                            }
                            catch (Exception ex)
                            {
                                lock (queue) queue.Enqueue(idx);
                                lock (urlLock) urlStale = true;
                                Log("chunk " + idx + " failed (" + ex.Message + "); retrying");
                                Thread.Sleep(backoff); backoff = Math.Min(backoff * 2, 30000);
                            }
                        }
                    });
                    t.IsBackground = true; t.Start(); threads.Add(t);
                }
                DateTime lastSave = DateTime.Now;
                while (true)
                {
                    bool alive = false; foreach (var t in threads) if (t.IsAlive) alive = true;
                    if (!alive) break;
                    Thread.Sleep(500);
                    if ((DateTime.Now - lastSave).TotalSeconds >= 5)
                    {
                        lastSave = DateTime.Now;
                        if (Interlocked.Exchange(ref dirty, 0) == 1) { fs.Flush(); lock (done) SaveState(path, node.Size, done); }
                        Status();
                    }
                }
                fs.Flush(true);
                lock (done) SaveState(path, node.Size, done);
            }
            if (fatal) { Message = fatalMsg; Fatal = true; State = "error"; Log("ERROR " + fatalMsg); return false; }
            if (stop) return false;
            foreach (bool b in done) if (!b) { Message = "Some parts are missing. Press Download again."; State = "error"; return false; }

            // ---- check the whole file with MEGA's checksum ----
            State = "verifying"; Status();
            Log("checking " + node.RelPath);
            bool ok = Verify(path, node, off, len);
            if (stop) return false;
            if (!ok)
            {
                Message = "The finished file did not pass MEGA's check: " + node.RelPath + ". Delete it and download again.";
                Fatal = true; State = "error"; Log("ERROR checksum mismatch for " + node.RelPath);
                DeleteStates(path);
                return false;
            }
            DeleteStates(path);
            Log("finished and checked OK: " + node.RelPath);
            State = "downloading";
            return true;
        }

        public long VerifyDone;
        bool Verify(string path, MegaNode node, List<long> off, List<int> len)
        {
            VerifyDone = 0;
            byte[] fileMac = new byte[16];
            byte[] buf = new byte[1048576];
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 1 << 20, FileOptions.SequentialScan))
            {
                for (int i = 0; i < off.Count; i++)
                {
                    if (stop) return false;
                    int l = len[i], r = 0;
                    while (r < l) { int k = fs.Read(buf, r, l - r); if (k <= 0) return false; r += k; }
                    byte[] cm = Crypto.ChunkMac(node.Key, node.Iv, buf, l);
                    for (int j = 0; j < 16; j++) fileMac[j] ^= cm[j];
                    fileMac = Crypto.EcbEncrypt(node.Key, fileMac);
                    VerifyDone += l;
                }
            }
            if (node.Size == 0) return true;
            for (int j = 0; j < 4; j++)
            {
                if ((byte)(fileMac[j] ^ fileMac[j + 4]) != node.MetaMac[j]) return false;
                if ((byte)(fileMac[j + 8] ^ fileMac[j + 12]) != node.MetaMac[j + 4]) return false;
            }
            return true;
        }

        static byte[] Fetch(string url, long start, int len)
        {
            var wr = (HttpWebRequest)WebRequest.Create(url + "/" + start + "-" + (start + len - 1));
            wr.Timeout = 30000; wr.ReadWriteTimeout = 60000; wr.KeepAlive = true;
            try
            {
                using (var r = (HttpWebResponse)wr.GetResponse())
                using (var s = r.GetResponseStream())
                {
                    byte[] buf = new byte[len];
                    int got = 0;
                    while (got < len) { int k = s.Read(buf, got, len - got); if (k <= 0) break; got += k; }
                    if (got != len) throw new IOException("short read " + got + "/" + len);
                    return buf;
                }
            }
            catch (WebException ex)
            {
                var hr = ex.Response as HttpWebResponse;
                if (hr != null && (int)hr.StatusCode == 509) throw new QuotaException();
                if (hr != null) throw new IOException("HTTP " + (int)hr.StatusCode);
                throw;
            }
        }
    }
}
