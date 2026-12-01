using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

// Full-document proof for the same source BRD, export options and property file.
// Never removes a net attribute: one consistent symbol table normalizes only UNUSED nets.
public sealed class SiXmlProofResult {
    public string Algorithm = "IPC2581-VerifiedXml-v1";
    public string Digest;
    public int UnusedNets;
    public long Nodes;
}
public sealed class SiXmlProof : IDisposable {
    private readonly CancellationTokenSource stop=new CancellationTokenSource();
    private readonly Task<SiXmlProofResult> task;
    private int disposed;
    public bool IsCompleted { get { return task.IsCompleted; } }
    private sealed class Symbols {
        public string Step;
        public string Namespace;
        public readonly Dictionary<string,int> Unused=new Dictionary<string,int>(StringComparer.Ordinal);
    }
    private static XmlReaderSettings Settings() {
        return new XmlReaderSettings { DtdProcessing=DtdProcessing.Prohibit, XmlResolver=null, IgnoreWhitespace=true };
    }
    private static bool IsUnused(string name) { return name!=null && Regex.IsMatch(name,"^Unused_[0-9A-Fa-f]{16}$",RegexOptions.CultureInvariant); }
    private static Symbols ReadSymbols(XmlReader r,CancellationToken token) {
        var s=new Symbols(); var logical=new HashSet<string>(StringComparer.Ordinal);
        int steps=0,headers=0; long n=0;
        while(r.Read()) {
            if ((++n & 2047)==0) token.ThrowIfCancellationRequested();
            if(r.NodeType!=XmlNodeType.Element) continue;
            if(r.Depth==0) {
                if(r.LocalName!="IPC-2581" || r.GetAttribute("revision")!="A") throw new InvalidDataException("Unsupported IPC root/revision.");
                s.Namespace=r.NamespaceURI;
            }
            if(r.NamespaceURI!=s.Namespace) continue;
            if(r.LocalName=="CadHeader") { headers++; if(r.GetAttribute("units")!="INCH") throw new InvalidDataException("Unexpected units."); }
            if(r.LocalName=="Step") { steps++; s.Step=r.GetAttribute("name"); }
            if(r.LocalName=="LogicalNet") {
                string name=r.GetAttribute("name");
                if(String.IsNullOrEmpty(name) || !logical.Add(name)) throw new InvalidDataException("Missing/duplicate LogicalNet name.");
                if(IsUnused(name)) {
                    if(r.GetAttribute("netClass")!="UNUSED") throw new InvalidDataException("Unused-looking name has another netClass.");
                    s.Unused.Add(name,s.Unused.Count+1);
                }
            }
        }
        token.ThrowIfCancellationRequested();
        if(steps!=1 || headers!=1 || (s.Step!="source" && s.Step!="source_prepared")) throw new InvalidDataException("Unsupported Step or CadHeader.");
        return s;
    }
    private static void Name(BinaryWriter w,XmlReader r) { w.Write(r.NamespaceURI); w.Write(r.LocalName); }
    private static void Value(BinaryWriter w,Symbols s,string tag,string key,string value,bool local) {
        int id;
        if(local && ((tag=="LogicalNet" || tag=="PhyNet") && key=="name" || tag=="Set" && key=="net") && IsUnused(value)) {
            if(!s.Unused.TryGetValue(value,out id)) throw new InvalidDataException("Undefined UNUSED reference.");
            w.Write((byte)1); w.Write(id.ToString(CultureInfo.InvariantCulture)); return;
        }
        if(local && ((tag=="Step" || tag=="StepRef") && key=="name" || tag=="BomHeader" && key=="assembly") && value==s.Step) {
            w.Write((byte)2); w.Write("BOARD"); return;
        }
        if(local && (tag=="Bom" || tag=="BomRef") && key=="name" && value=="BOM_"+s.Step) {
            w.Write((byte)3); w.Write("BOM"); return;
        }
        if(local && tag=="HistoryRecord" && (key=="lastChange" || key=="origination")) {
            DateTime date;
            if(!DateTime.TryParseExact(value,"yyyy-MM-dd'T'HH:mm:ss",CultureInfo.InvariantCulture,DateTimeStyles.None,out date)) throw new InvalidDataException("Unexpected history date format.");
            w.Write((byte)4); w.Write("TIME"); return;
        }
        // Unknown uses of normalized names must not silently lose a relationship.
        if(s.Unused.ContainsKey(value)) throw new InvalidDataException("Unsupported UNUSED reference location.");
        w.Write((byte)0); w.Write(value);
    }
    private static SiXmlProofResult Hash(XmlReader r,Symbols s,CancellationToken token) {
        var result=new SiXmlProofResult { UnusedNets=s.Unused.Count };
        var phy=new HashSet<string>(StringComparer.Ordinal); var features=new HashSet<string>(StringComparer.Ordinal);
        using(var sha=SHA256.Create())
        using(var crypto=new CryptoStream(Stream.Null,sha,CryptoStreamMode.Write))
        using(var buffer=new BufferedStream(crypto,65536))
        using(var w=new BinaryWriter(buffer,Encoding.UTF8)) {
            w.Write(result.Algorithm);
            while(r.Read()) {
                if((++result.Nodes & 2047)==0) token.ThrowIfCancellationRequested();
                switch(r.NodeType) {
                    case XmlNodeType.Element:
                        string tag=r.LocalName; bool local=r.NamespaceURI==s.Namespace;
                        if(local && tag=="PhyNet" && IsUnused(r.GetAttribute("name"))) phy.Add(r.GetAttribute("name"));
                        if(local && tag=="Set" && IsUnused(r.GetAttribute("net"))) features.Add(r.GetAttribute("net"));
                        w.Write((byte)'E'); Name(w,r);
                        var attrs=new List<string[]>();
                        if(r.MoveToFirstAttribute()) {
                            do { if(r.NamespaceURI!="http://www.w3.org/2000/xmlns/") attrs.Add(new string[]{r.NamespaceURI,r.LocalName,r.Value}); }
                            while(r.MoveToNextAttribute());
                            r.MoveToElement();
                        }
                        attrs.Sort(delegate(string[] a,string[] b) {
                            int c=StringComparer.Ordinal.Compare(a[0],b[0]); return c==0?StringComparer.Ordinal.Compare(a[1],b[1]):c;
                        });
                        w.Write(attrs.Count);
                        foreach(var a in attrs) { w.Write(a[0]); w.Write(a[1]); Value(w,s,tag,a[1],a[2],local && a[0]==""); }
                        if(r.IsEmptyElement) { w.Write((byte)'X'); Name(w,r); }
                        break;
                    case XmlNodeType.EndElement: w.Write((byte)'X'); Name(w,r); break;
                    case XmlNodeType.Text:
                    case XmlNodeType.CDATA:
                    case XmlNodeType.SignificantWhitespace: w.Write((byte)'T'); w.Write(r.Value); break;
                }
            }
            token.ThrowIfCancellationRequested();
            if(!phy.SetEquals(s.Unused.Keys) || !features.SetEquals(s.Unused.Keys)) throw new InvalidDataException("UNUSED logical/physical/feature coverage differs.");
            w.Flush(); buffer.Flush(); crypto.FlushFinalBlock();
            result.Digest=BitConverter.ToString(sha.Hash).Replace("-","");
        }
        return result;
    }
    private static SiXmlProofResult ReadPath(string path,CancellationToken token) {
        token.ThrowIfCancellationRequested(); Symbols s;
        using(var r=XmlReader.Create(path,Settings())) s=ReadSymbols(r,token);
        using(var r=XmlReader.Create(path,Settings())) return Hash(r,s,token);
    }
    private static SiXmlProofResult ReadText(string text,CancellationToken token) {
        token.ThrowIfCancellationRequested(); Symbols s;
        using(var input=new StringReader(text)) using(var r=XmlReader.Create(input,Settings())) s=ReadSymbols(r,token);
        using(var input=new StringReader(text)) using(var r=XmlReader.Create(input,Settings())) return Hash(r,s,token);
    }
    public SiXmlProof(string path) {
        task=Task.Factory.StartNew<SiXmlProofResult>(delegate { return ReadPath(path,stop.Token); },stop.Token,TaskCreationOptions.None,TaskScheduler.Default);
    }
    public SiXmlProofResult GetResult() { return task.GetAwaiter().GetResult(); }
    public void Cancel() { stop.Cancel(); }
    public void Dispose() {
        if(Interlocked.Exchange(ref disposed,1)!=0) return;
        stop.Cancel();
        task.ContinueWith(delegate(Task<SiXmlProofResult> t) { if(t.IsFaulted) { var observed=t.Exception; } t.Dispose(); stop.Dispose(); },TaskScheduler.Default);
    }
    public static void SelfTest() {
        const string a="<IPC-2581 revision='A'><Content><StepRef name='source'/><DictionaryStandard><Circle diameter='1'/></DictionaryStandard></Content>"+
            "<HistoryRecord origination='2026-11-11T17:00:00'/><CadHeader units='INCH'/><Step name='source'>"+
            "<LogicalNet name='Unused_0000000000000001' netClass='UNUSED'><PinRef componentRef='U1' pin='1'/></LogicalNet>"+
            "<PhyNet name='Unused_0000000000000001'/><LayerFeature layerRef='TOP'><Set net='Unused_0000000000000001'><Line x='1' y='2'/></Set></LayerFeature></Step></IPC-2581>";
        string b=a.Replace("source","source_prepared").Replace("0000000000000001","00000000000000AA").Replace("17:00:00","17:00:02").Replace("x='1' y='2'","y='2' x='1'");
        string digest=ReadText(a,CancellationToken.None).Digest;
        if(digest!=ReadText(b,CancellationToken.None).Digest) throw new InvalidOperationException("Consistent renaming failed.");
        if(digest!="9A07F0DF57B9DAA553BF63B71A6E6F9EC33BEAD9DE84D942187C318EC37455BF") throw new InvalidOperationException("Portable certificate digest self-test failed.");
        string namespaced=a.Replace("<IPC-2581 revision='A'>","<IPC-2581 xmlns='http://webstds.ipc.org/2581' revision='A'>")
            .Replace("<Content>","<Content><Text>\u6e2c\u8a66"+new string('x',140)+"</Text>");
        if(ReadText(namespaced,CancellationToken.None).Digest!="1FCC86574C13C330ACE2E5802F0559648799D1E02711B095402647EA102EEC91")
            throw new InvalidOperationException("Namespace/UTF8/long-string portable digest self-test failed.");
        foreach(string bad in new string[]{a.Replace("x='1'","x='3'"),a.Replace("diameter='1'","diameter='2'"),a.Replace("pin='1'","pin='2'")})
            if(digest==ReadText(bad,CancellationToken.None).Digest) throw new InvalidOperationException("Meaningful change not detected.");
        foreach(string bad in new string[]{a.Replace("net='Unused_0000000000000001'","net='Unused_0000000000000002'"),
            a.Replace("<PhyNet name='Unused_0000000000000001'/>",""),a.Replace("netClass='UNUSED'","netClass='SIGNAL'"),a.Replace("</IPC-2581>","<broken></IPC-2581>")}) {
            bool rejected=false; try { ReadText(bad,CancellationToken.None); } catch(Exception) { rejected=true; }
            if(!rejected) throw new InvalidOperationException("Invalid reference/document accepted.");
        }
        using(var c=new CancellationTokenSource()) {
            c.Cancel(); bool rejected=false;
            try { ReadText(a,c.Token); } catch(OperationCanceledException) { rejected=true; }
            if(!rejected) throw new InvalidOperationException("Cancellation failed.");
        }
    }
}
