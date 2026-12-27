import SwiftUI
import AppKit

@main struct GenerateIcon {
    @MainActor static func main() throws {
        if CommandLine.arguments.count == 2 {
            let decoded=URL(fileURLWithPath:CommandLine.arguments[1])
            for size in [16,32,128,256,512] {
                for scale in [1,2] {
                    let n=size*scale
                    let url=decoded.appendingPathComponent("icon_\(size)x\(size)"+(scale==2 ? "@2x":"")+".png")
                    let rep=NSBitmapImageRep(data:try Data(contentsOf:url))!
                    precondition(rep.pixelsWide==n && rep.pixelsHigh==n)
                    var green=0,empty=0,total=0
                    for x in stride(from:0,to:n,by:max(1,n/64)) {
                        for y in stride(from:0,to:n,by:max(1,n/64)) {
                            let c=rep.colorAt(x:x,y:y)!
                            total+=1
                            if c.alphaComponent<0.1 {empty+=1}
                            if c.alphaComponent>0.9 && abs(c.redComponent-0.12)<0.05 && abs(c.greenComponent-0.54)<0.05 && abs(c.blueComponent-0.43)<0.05 {green+=1}
                        }
                    }
                    precondition(green*8>total && empty*2>total,"Unexpected leaf icon")
                }
            }
            print("PASS pine and transparency in all ten packaged icon sizes")
            return
        }
        // Keep the exact sidebar symbol, font metrics and color. Only change output scale.
        let renderer = ImageRenderer(content: BrandLeaf().frame(width: 32, height: 32))
        renderer.isOpaque = false
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = size * scale
                renderer.scale = CGFloat(pixels) / 32
                guard let image = renderer.cgImage, image.width == pixels, image.height == pixels,
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                let suffix = scale == 2 ? "@2x" : ""
                let path = "Dayleaf.iconset/icon_\(size)x\(size)\(suffix).png"
                try png.write(to: URL(fileURLWithPath: path))
            }
        }
    }
}
