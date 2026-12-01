using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

// Optional diagnostic only. Does not rewrite exports or authorize native import.
// Only named non-copper artwork functions are excluded. Unknown functions stay
// protected. Ordered geometry, net relationships, voids and duplicate features
// remain significant; dictionary IDs are resolved to their actual definitions.
public sealed class SiLayerProofResult {
    public string Algorithm = "IPC2581-CopperDrill-v1";
    public readonly SortedDictionary<string,string> Sections = new SortedDictionary<string,string>(StringComparer.Ordinal);
    public readonly List<string> IgnoredArtworkLayers = new List<string>();
}
public sealed class SiLayerProof : IDisposable {
    private readonly CancellationTokenSource stop = new CancellationTokenSource();
    private readonly Task<SiLayerProofResult> task;
    private int disposed;
    public bool IsCompleted { get { return task.IsCompleted; } }
    private sealed class Reader {
        internal string Ns;
        internal readonly Dictionary<string,string> Layers = new Dictionary<string,string>(StringComparer.Ordinal);
        internal readonly Dictionary<string,int> Unused = new Dictionary<string,int>(StringComparer.Ordinal);
        internal readonly Dictionary<string,XmlElement> Entries = new Dictionary<string,XmlElement>(StringComparer.Ordinal);
        internal readonly Dictionary<string,string> Resolved = new Dictionary<string,string>(StringComparer.Ordinal);
        internal readonly HashSet<string> Resolving = new HashSet<string>(StringComparer.Ordinal);
        internal readonly CancellationToken Token;
        internal Reader(CancellationToken token) { Token=token; }
        internal static XmlReaderSettings Settings() {
            return new XmlReaderSettings { DtdProcessing=DtdProcessing.Prohibit, XmlResolver=null, IgnoreWhitespace=true };
        }
        internal static bool Ignored(string function) {
            return function=="SILKSCREEN" || function=="SOLDERMASK" || function=="PASTEMASK" || function=="DOCUMENT" || function=="ASSEMBLY";
        }
        private static string EntryType(string tag) {
            switch(tag) {
                case "StandardPrimitiveRef": return "EntryStandard";
                case "UserPrimitiveRef": return "EntryUser";
                case "LineDescRef": return "EntryLineDesc";
                case "ColorRef": return "EntryColor";
                case "FillDescRef": return "EntryFillDesc";
                case "FontRef": return "EntryFont";
                default: return null;
            }
        }
        private static bool IsUnused(string value) { return value!=null && Regex.IsMatch(value,"^Unused_[0-9A-Fa-f]{16}$"); }
        private string Net(string value) {
            if(String.IsNullOrEmpty(value)) throw new InvalidDataException("Missing net name.");
            if(!IsUnused(value)) return "NAMED#"+value;
            int id;
            if(!Unused.TryGetValue(value,out id)) throw new InvalidDataException("Undefined unused net: "+value);
            return "UNUSED#"+id;
        }
        internal void Metadata(XmlReader r) {
            int headers=0,steps=0; var logical=new HashSet<string>(StringComparer.Ordinal);
            while(r.Read()) {
                Token.ThrowIfCancellationRequested();
                if(r.NodeType!=XmlNodeType.Element) continue;
                if(r.Depth==0) {
                    if(r.LocalName!="IPC-2581" || r.GetAttribute("revision")!="A") throw new InvalidDataException("Unsupported IPC root/revision.");
                    Ns=r.NamespaceURI;
                }
                if(r.NamespaceURI!=Ns) throw new InvalidDataException("Foreign XML namespace.");
                string tag=r.LocalName;
                if(tag=="CadHeader") { headers++; if(r.GetAttribute("units")!="INCH") throw new InvalidDataException("Unexpected units."); }
                if(tag=="Step") steps++;
                if(tag=="Layer") {
                    string name=r.GetAttribute("name"), function=r.GetAttribute("layerFunction");
                    if(String.IsNullOrEmpty(name) || String.IsNullOrEmpty(function) || Layers.ContainsKey(name)) throw new InvalidDataException("Missing/duplicate layer.");
                    Layers.Add(name,function);
                }
                if(tag=="LogicalNet") {
                    string name=r.GetAttribute("name");
                    if(String.IsNullOrEmpty(name) || !logical.Add(name)) throw new InvalidDataException("Missing/duplicate logical net.");
                    if(IsUnused(name)) {
                        if(r.GetAttribute("netClass")!="UNUSED") throw new InvalidDataException("Unexpected unused net class.");
                        Unused.Add(name,Unused.Count+1);
                    }
                }
                if(tag.StartsWith("Entry",StringComparison.Ordinal) && r.GetAttribute("id")!=null) {
                    string key=tag+":"+r.GetAttribute("id");
                    if(Entries.ContainsKey(key)) throw new InvalidDataException("Duplicate dictionary entry: "+key);
                    var doc=new XmlDocument();doc.XmlResolver=null;
                    using(var sub=r.ReadSubtree()) doc.Load(sub);
                    Entries.Add(key,doc.DocumentElement);
                }
            }
            if(headers!=1 || steps!=1 || Layers.Count<2) throw new InvalidDataException("Incomplete IPC structure.");
        }
        private string Resolve(string type,string id) {
            string key=type+":"+id, result; XmlElement entry;
            if(Resolved.TryGetValue(key,out result)) return result;
            if(!Entries.TryGetValue(key,out entry)) throw new InvalidDataException("Undefined dictionary entry: "+key);
            if(!Resolving.Add(key)) throw new InvalidDataException("Cyclic dictionary reference: "+key);
            try {
                using(var r=new XmlNodeReader(entry)) result=Hash(r,true);
                Resolved.Add(key,result);return result;
            } finally { Resolving.Remove(key); }
        }
        private void Name(BinaryWriter w,XmlReader r) { w.Write(r.NamespaceURI);w.Write(r.LocalName); }
        internal string Hash(XmlReader r,bool omitRootId) {
            using(var sha=SHA256.Create())
            using(var crypto=new CryptoStream(Stream.Null,sha,CryptoStreamMode.Write))
            using(var buffer=new BufferedStream(crypto,65536))
            using(var w=new BinaryWriter(buffer,Encoding.UTF8)) {
                int rootDepth=-1;
                while(r.Read()) {
                    Token.ThrowIfCancellationRequested();
                    switch(r.NodeType) {
                        case XmlNodeType.Element:
                            if(r.NamespaceURI!=Ns) throw new InvalidDataException("Foreign geometry namespace.");
                            if(rootDepth<0) rootDepth=r.Depth;
                            string tag=r.LocalName, type=EntryType(tag);bool omit=omitRootId && r.Depth==rootDepth;
                            w.Write((byte)'E');Name(w,r);
                            var attrs=new List<string[]>();
                            if(r.MoveToFirstAttribute()) {
                                do {
                                    if(r.NamespaceURI=="http://www.w3.org/2000/xmlns/" || (omit && r.NamespaceURI=="" && r.LocalName=="id")) continue;
                                    string v=r.Value;
                                    if(r.NamespaceURI=="") {
                                        if(type!=null && r.LocalName=="id") v="DEFINITION#"+Resolve(type,v);
                                        if((tag=="Set" && r.LocalName=="net") || ((tag=="LogicalNet" || tag=="PhyNet") && r.LocalName=="name")) v=Net(v);
                                    }
                                    attrs.Add(new string[]{r.NamespaceURI,r.LocalName,v});
                                } while(r.MoveToNextAttribute());
                                r.MoveToElement();
                            }
                            if(type!=null && String.IsNullOrEmpty(r.GetAttribute("id"))) throw new InvalidDataException("Missing dictionary reference ID.");
                            attrs.Sort(delegate(string[] a,string[] b) { int c=StringComparer.Ordinal.Compare(a[0],b[0]);return c==0?StringComparer.Ordinal.Compare(a[1],b[1]):c; });
                            w.Write(attrs.Count);
                            foreach(var a in attrs) { w.Write(a[0]);w.Write(a[1]);w.Write(a[2]); }
                            if(r.IsEmptyElement) { w.Write((byte)'X');Name(w,r); }
                            break;
                        case XmlNodeType.EndElement: w.Write((byte)'X');Name(w,r);break;
                        case XmlNodeType.Text:
                        case XmlNodeType.CDATA:
                        case XmlNodeType.SignificantWhitespace: w.Write((byte)'T');w.Write(r.Value);break;
                    }
                }
                w.Flush();buffer.Flush();crypto.FlushFinalBlock();return BitConverter.ToString(sha.Hash).Replace("-","");
            }
        }
        internal SiLayerProofResult Collect(XmlReader r) {
            var result=new SiLayerProofResult();var numbered=new Dictionary<string,int>();
            var featureLayers=new HashSet<string>(StringComparer.Ordinal);
            while(r.Read()) {
                Token.ThrowIfCancellationRequested();
                if(r.NodeType!=XmlNodeType.Element) continue;
                string tag=r.LocalName,key=null;
                if(tag=="LayerFeature") {
                    string layer=r.GetAttribute("layerRef"),function;
                    if(layer==null || !Layers.TryGetValue(layer,out function) || !featureLayers.Add(layer)) throw new InvalidDataException("Undefined/duplicate LayerFeature.");
                    if(Ignored(function)) {
                        result.IgnoredArtworkLayers.Add(layer);
                        using(var sub=r.ReadSubtree()) while(sub.Read()) Token.ThrowIfCancellationRequested();
                        continue;
                    }
                    key="Features:"+layer;
                } else if(tag=="Layer" && !Ignored(r.GetAttribute("layerFunction"))) key="Layer:"+r.GetAttribute("name");
                else if(tag=="LogicalNet" || tag=="PhyNet") key=tag+":"+Net(r.GetAttribute("name"));
                else if(tag=="Stackup" || tag=="Span" || tag=="Profile") {
                    int n;numbered.TryGetValue(tag,out n);numbered[tag]=n+1;key=tag+":"+n;
                }
                if(key!=null) {
                    if(result.Sections.ContainsKey(key)) throw new InvalidDataException("Duplicate comparison section: "+key);
                    using(var sub=r.ReadSubtree()) result.Sections.Add(key,Hash(sub,false));
                }
            }
            int copper=0;
            foreach(var layer in Layers) if(layer.Value=="CONDUCTOR" || layer.Value=="PLANE") {
                copper++;if(!featureLayers.Contains(layer.Key)) throw new InvalidDataException("Missing copper features: "+layer.Key);
            }
            if(copper<2) throw new InvalidDataException("Insufficient copper layers.");
            result.IgnoredArtworkLayers.Sort(StringComparer.Ordinal);return result;
        }
    }
    private static SiLayerProofResult ReadPath(string path,CancellationToken token) {
        var state=new Reader(token);
        using(var r=XmlReader.Create(path,Reader.Settings())) state.Metadata(r);
        using(var r=XmlReader.Create(path,Reader.Settings())) return state.Collect(r);
    }
    public SiLayerProof(string path) {
        task=Task.Factory.StartNew<SiLayerProofResult>(delegate { return ReadPath(path,stop.Token); },stop.Token,TaskCreationOptions.None,TaskScheduler.Default);
    }
    public SiLayerProofResult GetResult() { return task.GetAwaiter().GetResult(); }
    public void Cancel() { stop.Cancel(); }
    public void Dispose() {
        if(Interlocked.Exchange(ref disposed,1)!=0) return;
        stop.Cancel();task.ContinueWith(delegate(Task<SiLayerProofResult> t) { if(t.IsFaulted) { var observed=t.Exception; } t.Dispose();stop.Dispose(); },TaskScheduler.Default);
    }
}
