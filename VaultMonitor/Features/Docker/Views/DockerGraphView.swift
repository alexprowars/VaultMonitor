import SwiftUI

struct DockerGraphView: View {
    let connection: SSHSession
    @Environment(\.dismiss) private var dismiss
    @State private var nodes = Feed<[DockerNode]>()
    @State private var filter = ""
    @State private var selected: String?
    @State private var refresh = UUID()
    private var filtered: [DockerNode] {
        (nodes.value ?? []).filter {
            filter.isEmpty || ([$0.name] + $0.networks + $0.volumes).joined(separator:" ").localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        VStack(spacing: Spacing.panel) {
            HStack {
                Label(tr("Resource map"),systemImage:"point.3.connected.trianglepath.dotted").font(.dialogTitle)
                Spacer()
                SearchBox(query:$filter,hint:tr("Search")).frame(width:205)
                IconButton("arrow.clockwise",tr("Refresh")) { refresh = UUID() }
            }
            HStack {
                heading(tr("Networks"), "network", Palette.blue)
                Spacer()
                heading(tr("Containers"), "cube", Palette.purple)
                Spacer()
                heading(tr("Volumes"), "externaldrive", Palette.green)
            }.padding(.horizontal,15)
            if let error = nodes.error { PanelMessage(message:error,failed:true) }
            else if nodes.loading { ProgressView().frame(maxHeight:.infinity) }
            else if filtered.isEmpty { PanelMessage(message:tr("No entries")) }
            else {
                ScrollView {
                    Diagram(data:filtered, selection:$selected)
                }.panel()
            }
            HStack {
                Text(tr("Select a node to highlight its connections.")).foregroundStyle(Palette.muted)
                Spacer()
                Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            }
        }.frame(height:470).sheetBody(width:780)
            .task(id: refresh) {
                selected = nil
                await nodes.loadTopology(on: connection)
            }.onChange(of: filter) { selected = nil }
    }
    private func heading(_ title: String, _ symbol: String, _ color: Color) -> some View {
        Label(title,systemImage:symbol).foregroundStyle(color).fontWeight(.semibold).frame(width:170)
    }
}

private struct Diagram: View {
    let data: [DockerNode]
    @Binding var selection: String?
    private struct Vertex: Identifiable {
        let id, title: String
        let color: Color
        let point: CGPoint
    }
    private struct Edge {
        let left,right: Vertex
        var color: Color { left.id.hasPrefix("n/") ? Palette.blue : Palette.green }
    }
    var body: some View {
        let nets = Set(data.flatMap(\.networks)).sorted()
        let volumes = Set(data.flatMap(\.volumes)).sorted()
        let height = max(300,CGFloat(max(nets.count,volumes.count,data.count))*55+12)
        GeometryReader { geo in
            let map = layout(nets,volumes,width:geo.size.width,height:height)
            let live = map.1.filter { selection == $0.left.id || selection == $0.right.id }
            let ids = Set(live.flatMap { [$0.left.id,$0.right.id] })
            ZStack(alignment:.topLeading) {
                Canvas { context,_ in
                    for edge in map.1 {
                        let strong = edge.left.id == selection || edge.right.id == selection
                        let a = edge.left.point, b = edge.right.point
                        var line = Path()
                        line.move(to: CGPoint(x:a.x+84,y:a.y))
                        line.addCurve(to: CGPoint(x:b.x-84,y:b.y),
                                      control1:CGPoint(x:(a.x+b.x)/2,y:a.y),control2:CGPoint(x:(a.x+b.x)/2,y:b.y))
                        context.stroke(line,with:.color(edge.color.opacity(strong ? 1 : selection == nil ? 0.48 : 0.10)),lineWidth:strong ? 2.5 : 1.4)
                    }
                }
                ForEach(map.0) { node in
                    let active = selection == node.id
                    Button { selection = active ? nil : node.id } label: {
                        Text(node.title).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                            .padding(.horizontal, Spacing.compact).frame(width:168,height:33)
                            .foregroundStyle(active ? Color.white : Palette.text)
                            .background(active ? node.color : node.color.opacity(0.10),in:RoundedRectangle(cornerRadius:8))
                            .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(node.color.opacity(0.5)))
                    }.buttonStyle(.plain).help(node.title).position(node.point)
                        .opacity(active || selection == nil || ids.contains(node.id) ? 1 : 0.4)
                }
            }
        }.frame(height:height)
    }

    private func layout(_ nets:[String], _ volumes:[String], width:CGFloat,height:CGFloat) -> ([Vertex],[Edge]) {
        func point(_ x:CGFloat,_ i:Int,_ count:Int) -> CGPoint {
            CGPoint(x:x,y:(CGFloat(i)+0.5)*height/CGFloat(count))
        }
        let left = nets.enumerated().map { Vertex(id:"n/"+$1,title:$1,color:Palette.blue,point:point(101,$0,nets.count)) }
        let right = volumes.enumerated().map { Vertex(id:"v/"+$1,title:$1,color:Palette.green,point:point(width-101,$0,volumes.count)) }
        let center = data.enumerated().map { Vertex(id:"c/"+$1.name,title:$1.name,color:$1.running ? Palette.purple : Palette.muted,point:point(width/2,$0,data.count)) }
        let keys = Dictionary(uniqueKeysWithValues:(left+right).map { ($0.id,$0) })
        var edges = [Edge]()
        for (i,node) in data.enumerated() {
            for name in node.networks { if let v = keys["n/"+name] { edges.append(Edge(left:v,right:center[i])) } }
            for name in node.volumes { if let v = keys["v/"+name] { edges.append(Edge(left:center[i],right:v)) } }
        }
        return (left+center+right,edges)
    }
}
