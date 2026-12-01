import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let configuration = NSImage.SymbolConfiguration(pointSize: 48, weight: .medium)
guard let symbol = NSImage(systemSymbolName: "lightbulb", accessibilityDescription: nil)?
    .withSymbolConfiguration(configuration),
    let tiff = symbol.tiffRepresentation,
    let bitmap = NSBitmapImageRep(data: tiff),
    let png = bitmap.representation(using: .png, properties: [:])
else {
    throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: destination])
}

try png.write(to: destination)
