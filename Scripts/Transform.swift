import Foundation
import CoreImage
import ImageIO
import Vision
import AVFoundation
import PDFKit
import UniformTypeIdentifiers

// One explicit request per process. Vision, PDF and video buffers leave with the helper.
func reject(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("Nook: "+message+"\n").utf8))
    exit(1)
}
func write(_ image: CGImage, _ type: UTType, to url: URL, quality: Double = 0.76) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
        reject("无法创建输出文件")
    }
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { reject("无法写入图片") }
}
func loadImage(_ url: URL, limit: Int) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache:false] as CFDictionary),
          CGImageSourceGetCount(source) == 1,
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
          ] as CFDictionary) else { reject("请选择一张可读取的静态图片") }
    return image
}

func paper(_ input: URL, to output: URL, split: Bool) throws {
    guard let doc = CGPDFDocument(input as CFURL), !doc.isEncrypted, (1...500).contains(doc.numberOfPages) else {
        reject("请选择未加密且不超过 500 页的 PDF")
    }
    if split { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false) }
    let pages = split ? PDFDocument(url: input) : nil
    let combined = split ? nil : CGContext(output as CFURL, mediaBox: nil, nil)
    if !split && combined == nil { reject("无法创建 PDF") }
    for index in 1...doc.numberOfPages {
        autoreleasepool {
            guard let page = doc.page(at: index) else { reject("无法读取 PDF 页面") }
            if split {
                let url = output.appendingPathComponent(String(format: "%03d.pdf", index))
                let part = PDFDocument()
                guard let original = pages?.page(at: index - 1)?.copy() as? PDFPage else { reject("页面拆分失败") }
                part.insert(original, at: 0)
                guard part.write(to: url) else { reject("页面拆分失败") }
                return
            }
            var box = page.getBoxRect(.cropBox)
            if page.rotationAngle % 180 != 0 { box.size = CGSize(width: box.height, height: box.width) }
            guard box.width > 0, box.height > 0, box.width < 30000, box.height < 30000 else { reject("页面尺寸异常") }
            box.origin = .zero
            let ratio = min(1.65, 1800 / max(box.width,box.height))
            let size = CGRect(x: 0, y: 0, width: max(1, round(box.width*ratio)), height: max(1, round(box.height*ratio)))
            guard let pdf = combined,
                  let canvas = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { reject("无法生成精简副本") }
            canvas.setFillColor(gray: 1, alpha: 1)
            canvas.fill(size)
            canvas.concatenate(page.getDrawingTransform(.cropBox, rect: size, rotate: 0, preserveAspectRatio: true))
            canvas.drawPDFPage(page)
            guard let image = canvas.makeImage() else { reject("无法生成精简副本") }
            let data = NSMutableData()
            guard let dst = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { reject("无法创建图片") }
            CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality:0.70] as CFDictionary)
            guard CGImageDestinationFinalize(dst), let provider = CGDataProvider(data: data),
                  let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { reject("无法处理页面") }
            pdf.beginPage(mediaBox: &box)
            pdf.draw(jpeg, in: box)
            pdf.endPage()
        }
    }
    combined?.closePDF()
    if !split, let a = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize,
       let b = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize, b >= a {
        reject("原 PDF 已更小，未生成多余副本")
    }
}

func movie(_ input: URL, to output: URL, kind: String) async throws {
    let asset = AVURLAsset(url: input, options: [AVURLAssetAllowsCellularAccessKey: false])
    guard try await !asset.loadTracks(withMediaType: kind == "audio" ? .audio : .video).isEmpty else { reject("不支持此视频") }
    if kind == "gif" {
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite && duration > 0 else { reject("无法获取视频时长") }
        let reader = AVAssetImageGenerator(asset: asset)
        reader.appliesPreferredTrackTransform = true
        reader.maximumSize = CGSize(width: 480, height: 480)
        reader.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 20)
        reader.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
        let frames = min(50, max(1, Int(ceil(min(5,duration)*10))))
        guard let dest = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, frames, nil)
        else { reject("无法创建 GIF") }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        for i in 0..<frames {
            let (frame, _) = try await reader.image(at: CMTime(value: Int64(i), timescale: 10))
            CGImageDestinationAddImage(dest, frame, [kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.1]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { reject("导出 GIF 失败") }
        return
    }
    let audio = kind == "audio"
    let preset = audio ? AVAssetExportPresetAppleM4A : AVAssetExportPresetMediumQuality
    let type: AVFileType = audio ? .m4a : .mp4
    guard let export = AVAssetExportSession(asset: asset, presetName: preset),
          export.supportedFileTypes.contains(type) else { reject("视频格式不适用") }
    if #available(macOS 15.0, *) { try await export.export(to: output, as: type) }
    else {
        export.outputURL = output
        export.outputFileType = type
        await export.export()
        guard export.status == .completed else { reject("视频导出失败") }
    }
}

@main struct Transform {
    static func main() async {
        guard CommandLine.arguments.count == 4 else { exit(1) }
        let kind = CommandLine.arguments[1]
        let input = URL(fileURLWithPath: CommandLine.arguments[2])
        let output = URL(fileURLWithPath: CommandLine.arguments[3])
        do {
            switch kind {
            case "qr":
                let data = try Data(contentsOf: input)
                guard data.count <= 2000, let qr = CIFilter(name:"CIQRCodeGenerator", parameters:["inputMessage":data,"inputCorrectionLevel":"M"])?.outputImage else { reject("网址过长") }
                let padded = qr.extent.insetBy(dx: -4, dy: -4)
                let scale = max(1, floor(900 / padded.width))
                let image = qr.composited(over: CIImage(color: .white).cropped(to: padded)).transformed(by: .init(scaleX: scale, y: scale))
                guard let cg = CIContext().createCGImage(image, from: image.extent) else { reject("二维码生成失败") }
                write(cg, .png, to: output)
            case "cutout":
                let handler = VNImageRequestHandler(cgImage: loadImage(input, limit: 4096))
                let request = VNGenerateForegroundInstanceMaskRequest()
                try handler.perform([request])
                guard let mask = request.results?.first, !mask.allInstances.isEmpty else { reject("未找到可分离的主体") }
                let pixels = try mask.generateMaskedImage(ofInstances: mask.allInstances, from: handler, croppedToInstancesExtent: false)
                let image = CIImage(cvPixelBuffer: pixels)
                guard let cg = CIContext().createCGImage(image, from: image.extent) else { reject("无法移除背景") }
                write(cg, .png, to: output)
            case "small":
                let image = loadImage(input, limit: 2048)
                guard let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { reject("无法处理图片") }
                let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                canvas.setFillColor(gray: 1, alpha: 1)
                canvas.fill(rect)
                canvas.draw(image, in: rect)
                guard let flattened = canvas.makeImage() else { reject("无法处理图片") }
                write(flattened, .jpeg, to: output)
            case "split", "flatten": try paper(input, to: output, split: kind == "split")
            case "audio", "video", "gif": try await movie(input, to: output, kind: kind)
            default: reject("不支持此操作")
            }
        } catch { reject("处理失败，请检查文件格式与访问权限") }
    }
}
