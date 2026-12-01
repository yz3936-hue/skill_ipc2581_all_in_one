using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

// Reads the entire XML; it never edits, filters, or rewrites the export.
public sealed class OverlayXmlLayer {
    public string Name;
    public string Function;
    public string Side;
    public string Polarity;
}
public sealed class OverlayXmlFacts {
    public string RootName;
    public string Revision;
    public string Units;
    public int HeaderCount;
    public int StepCount;
    public int StackupCount;
    public readonly List<OverlayXmlLayer> Layers = new List<OverlayXmlLayer>();
    public readonly List<string> StackupLayers = new List<string>();
    internal void Observe(XmlReader reader) {
        if (reader.NodeType != XmlNodeType.Element) return;
        if (reader.Depth == 0) { RootName=reader.LocalName; Revision=reader.GetAttribute("revision"); }
        if (reader.LocalName == "CadHeader") { HeaderCount++; Units=reader.GetAttribute("units"); }
        if (reader.LocalName == "Step") StepCount++;
        if (reader.LocalName == "Stackup") StackupCount++;
        if (reader.LocalName == "StackupLayer") StackupLayers.Add(reader.GetAttribute("layerOrGroupRef"));
        if (reader.LocalName == "Layer") Layers.Add(new OverlayXmlLayer {
            Name=reader.GetAttribute("name"), Function=reader.GetAttribute("layerFunction"),
            Side=reader.GetAttribute("side"), Polarity=reader.GetAttribute("polarity") });
    }
}
public sealed class OverlayXmlFeatureScanner : IDisposable {
    private readonly CancellationTokenSource stop = new CancellationTokenSource();
    private readonly Task<string[]> worker;
    private int disposed;
    private long nodes;
    private readonly OverlayXmlFacts facts = new OverlayXmlFacts();
    public bool IsCompleted { get { return worker.IsCompleted; } }
    public long NodesRead { get { return Interlocked.Read(ref nodes); } }
    private static XmlReaderSettings Settings() {
        return new XmlReaderSettings { DtdProcessing=DtdProcessing.Ignore, XmlResolver=null };
    }
    private static string[] Collect(XmlReader reader, CancellationToken token, Action<long> progress, OverlayXmlFacts facts = null) {
        var featureTypes = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "Pad", "Line", "Arc", "Polyline", "Contour", "Text", "Hole", "Slot",
            "UserSpecial", "UserPrimitiveRef", "StandardPrimitiveRef"
        };
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        string current = null;
        long count = 0;
        token.ThrowIfCancellationRequested();
        while (reader.Read()) {
            count++;
            if (facts != null) facts.Observe(reader);
            if ((count & 4095) == 0) {
                token.ThrowIfCancellationRequested();
                if (progress != null) progress(count);
            }
            if (String.Equals(reader.LocalName,"LayerFeature",StringComparison.OrdinalIgnoreCase)) {
                current = null;
                if (reader.NodeType == XmlNodeType.Element && !reader.IsEmptyElement)
                    current = reader.GetAttribute("layerRef");
            } else if (!String.IsNullOrEmpty(current) && reader.NodeType == XmlNodeType.Element &&
                featureTypes.Contains(reader.LocalName)) {
                names.Add(current);
            }
        }
        token.ThrowIfCancellationRequested();
        if (progress != null) progress(count);
        var result = new string[names.Count];
        names.CopyTo(result);
        return result;
    }
    public OverlayXmlFeatureScanner(string path) {
        worker = Task.Factory.StartNew<string[]>(delegate {
            using (XmlReader reader = XmlReader.Create(path, Settings())) {
                return Collect(reader,stop.Token,delegate(long value) { Interlocked.Exchange(ref nodes,value); },facts);
            }
        },stop.Token,TaskCreationOptions.None,TaskScheduler.Default);
    }
    public string[] GetNames() { return worker.GetAwaiter().GetResult(); }
    public OverlayXmlFacts GetFacts() { GetNames(); return facts; }
    public void Cancel() { stop.Cancel(); }
    public void Dispose() {
        if (Interlocked.Exchange(ref disposed,1) != 0) return;
        stop.Cancel();
        // Dispose resources after the reader closes, also when the caller cancels early.
        worker.ContinueWith(delegate(Task<string[]> done) {
            if (done.IsFaulted) { AggregateException observed = done.Exception; }
            done.Dispose();
            stop.Dispose();
        },TaskScheduler.Default);
    }
    private static string[] ReadText(string text, CancellationToken token) {
        using (var input = new StringReader(text))
        using (var reader = XmlReader.Create(input,Settings())) { return Collect(reader,token,null); }
    }
    // Small executable acceptance cases run once after loading on the Windows host.
    public static void SelfTest() {
        string[] names = ReadText("<r xmlns='urn:test'><Pad/><LayerFeature layerRef='TOP'><Pad/></LayerFeature>" +
            "<Line/><LayerFeature layerRef='EMPTY'/><LayerFeature layerRef='NO_FEATURE'><Other/></LayerFeature>" +
            "<LayerFeature layerRef='L2'><Features><Arc/></Features></LayerFeature>" +
            "<LayerFeature layerRef='top'><Line/></LayerFeature><LayerFeature><Pad/></LayerFeature></r>",CancellationToken.None);
        var got = new HashSet<string>(names,StringComparer.OrdinalIgnoreCase);
        if (!got.SetEquals(new string[] {"TOP","L2"})) throw new InvalidOperationException("XML layer self-test failed.");
        string[] types = {"Pad","Line","Arc","Polyline","Contour","Text","Hole","Slot","UserSpecial","UserPrimitiveRef","StandardPrimitiveRef"};
        foreach (string type in types) {
            if (ReadText("<r><LayerFeature layerRef='A'><"+type+"/></LayerFeature></r>",CancellationToken.None).Length != 1)
                throw new InvalidOperationException("XML feature self-test failed: "+type);
        }
        var facts = new OverlayXmlFacts();
        using (var input = new StringReader("<IPC-2581 revision='A'><CadHeader units='INCH'/>" +
            "<Layer name='TOP' layerFunction='CONDUCTOR' side='TOP' polarity='POSITIVE'/>" +
            "<Stackup><StackupLayer layerOrGroupRef='TOP'/></Stackup><Step>" +
            "<LayerFeature layerRef='TOP'><Pad/></LayerFeature></Step></IPC-2581>"))
        using (var reader = XmlReader.Create(input,Settings())) { Collect(reader,CancellationToken.None,null,facts); }
        if (facts.RootName != "IPC-2581" || facts.Revision != "A" || facts.HeaderCount != 1 ||
            facts.Units != "INCH" || facts.StackupCount != 1 || facts.StepCount != 1 ||
            facts.Layers.Count != 1 || facts.Layers[0].Name != "TOP" || facts.Layers[0].Function != "CONDUCTOR" ||
            facts.Layers[0].Side != "TOP" || facts.Layers[0].Polarity != "POSITIVE" ||
            facts.StackupLayers.Count != 1 || facts.StackupLayers[0] != "TOP")
            throw new InvalidOperationException("XML metadata self-test failed.");
        bool rejected = false;
        try { ReadText("<r><LayerFeature layerRef='TOP'><Pad/></LayerFeature><broken></r>",CancellationToken.None); }
        catch (XmlException) { rejected = true; }
        if (!rejected) throw new InvalidOperationException("XML full-document self-test failed.");
        using (var cancel = new CancellationTokenSource()) {
            cancel.Cancel(); rejected = false;
            try { ReadText("<r/>",cancel.Token); } catch (OperationCanceledException) { rejected = true; }
            if (!rejected) throw new InvalidOperationException("XML cancellation self-test failed.");
        }
    }
}
