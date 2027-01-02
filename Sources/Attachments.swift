import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Something dropped on the panel: it's added together with what the panel shows.
struct Attached: Identifiable {
    /// Nil while another app still writes it.
    var thing: Dropped?
    var extras = Extras()
    var arrival: Arrival
    var id: UUID { arrival.item.id }
}

/// All of the panel: takes drops, wherever on it they land.
final class DropArea: NSView {
    var canDrop: () -> Bool = { false }, onAim: (Bool) -> Void = { _ in }, onDrop: (NSPasteboard) -> Bool = { _ in false }

    init(_ inside: NSView) {
        super.init(frame: inside.frame)
        wantsLayer = true
        inside.autoresizingMask = [.width, .height]
        addSubview(inside)
        registerForDraggedTypes(DropReader.acceptedTypes)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point).flatMap { $0 === self ? nil : $0 } }

    private func operation(_ sender: NSDraggingInfo) -> NSDragOperation {
        canDrop() ? [.copy, .generic, .link].first { sender.draggingSourceOperationMask.contains($0) } ?? [] : []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { let now = operation(sender); onAim(!now.isEmpty); return now }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { operation(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { onAim(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onAim(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { onAim(false); return canDrop() && onDrop(sender.draggingPasteboard) }
}

/// The cursor in the panel's fields. A file dropped on a field is an attachment too, not its path as words.
final class PanelEditor: NSTextView {
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }
}

/// What was dropped, beside each other: a small picture, the name, and a button that takes it away again.
struct AttachedRow: View {
    let all: [Attached], remove: (UUID) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) { ForEach(all) { one in Chip(one: one) { remove(one.id) } } }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .clipShape(.rect(cornerRadius: 9))
        .frame(height: 44)
    }

    private struct Chip: View {
        let one: Attached, remove: () -> Void
        @State private var picture: NSImage?

        var body: some View {
            HStack(spacing: 7) {
                Group {
                    if one.thing == nil { ProgressView().controlSize(.small) }
                    else if let color = one.arrival.item.color, color.count > 2 { RoundedRectangle(cornerRadius: 5).fill(Color(red: color[0], green: color[1], blue: color[2])) }
                    else if let shown = one.arrival.image ?? picture { Image(nsImage: shown).resizable().interpolation(.high).scaledToFit().clipShape(.rect(cornerRadius: 3)) }
                    else { Image(systemName: one.arrival.item.kind == .link ? "link" : one.arrival.item.kind == .text ? "text.alignleft" : "doc").foregroundStyle(.secondary) }
                }
                .frame(width: 30, height: 30)
                Text(one.arrival.item.title).font(.callout).lineLimit(1).truncationMode(.middle).frame(maxWidth: 130, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                Button("Remove", systemImage: "xmark.circle.fill", action: remove).labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(.leading, 7).padding(.trailing, 9)
            .frame(height: 44)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 9))
            .help(one.arrival.item.linked.map { "Link to the original: \($0)" } ?? one.arrival.item.title)
            .task(id: one.thing == nil) {
                guard one.arrival.image == nil, let file = one.arrival.file else { return }
                let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 30, height: 30), scale: 2, representationTypes: .all)
                picture = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request))?.nsImage ?? NSWorkspace.shared.icon(forFile: file.path)
            }
        }
    }
}
