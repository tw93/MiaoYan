import AppKit

extension NSImage {
    public var height: CGFloat { size.height }
    public var width: CGFloat { size.width }

    public var jpgData: Data? {
        guard let tiffRepresentation = tiffRepresentation,
            let bitmapImage = NSBitmapImageRep(data: tiffRepresentation)
        else { return nil }

        return bitmapImage.representation(using: .jpeg, properties: [:])
    }

    public var cgImage: CGImage? {
        var rect = CGRect(origin: .zero, size: size)
        return self.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
