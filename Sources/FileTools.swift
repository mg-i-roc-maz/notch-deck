import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// What a file on the shelf is, as far as the file tools are concerned.
enum FileKind: Hashable {
    case pdf, image, document, other

    /// Text documents the macOS text system reads: Word, RTF, OpenDocument, web pages and plain text.
    static let documentTypes: [String: NSAttributedString.DocumentType] = [
        "docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument,
        "html": .html, "htm": .html, "txt": .plain, "text": .plain, "md": .plain,
    ]

    init(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            self = .other
        } else if ext == "pdf" {
            self = .pdf
        } else if Self.documentTypes[ext] != nil {
            self = .document
        } else if let type = UTType(filenameExtension: ext), type.conforms(to: .image), ext != "svg" {
            self = .image
        } else {
            self = .other
        }
    }
}

/// A format a file can be converted to.
enum FileFormat: String, CaseIterable, Identifiable {
    case png, jpeg, heic, tiff, pdf, docx, rtf, txt
    var id: String { rawValue }

    var ext: String { self == .jpeg ? "jpg" : rawValue }

    var title: String {
        switch self {
        case .docx: return "Word"
        case .txt: return L("Testo", "Text")
        default: return rawValue.uppercased()
        }
    }

    var isImage: Bool { [.png, .jpeg, .heic, .tiff].contains(self) }

    var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        case .pdf: return .pdf
        case .docx: return UTType("org.openxmlformats.wordprocessingml.document") ?? .data
        case .rtf: return .rtf
        case .txt: return .plainText
        }
    }

    /// The image format a file already has, to keep it when only the size changes.
    static func imageFormat(of url: URL) -> FileFormat {
        switch url.pathExtension.lowercased() {
        case "png": return .png
        case "heic", "heif": return .heic
        case "tif", "tiff": return .tiff
        default: return .jpeg
        }
    }

    /// The formats offered for a mix of files: those at least one of them can become.
    static func offered(for kinds: Set<FileKind>) -> [FileFormat] {
        var formats = Set<FileFormat>()
        if kinds.contains(.image) { formats.formUnion([.png, .jpeg, .heic, .tiff, .pdf]) }
        if kinds.contains(.pdf) { formats.formUnion([.png, .jpeg, .heic, .tiff, .txt]) }
        if kinds.contains(.document) { formats.formUnion([.pdf, .docx, .rtf, .txt]) }
        return allCases.filter(formats.contains)
    }
}

/// Ways to make a file lighter.
enum Reduction: String, CaseIterable, Identifiable {
    case light, max2048, max1280, half, pdf
    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return L("Leggera", "Light")
        case .max2048: return "2048 px"
        case .max1280: return "1280 px"
        case .half: return "50%"
        case .pdf: return L("PDF leggero", "Light PDF")
        }
    }

    var help: String {
        switch self {
        case .light: return L("Immagini in JPEG di qualità media", "Images as medium-quality JPEG")
        case .max2048: return L("Immagini al massimo di 2048 pixel per lato", "Images at most 2048 pixels a side")
        case .max1280: return L("Immagini al massimo di 1280 pixel per lato", "Images at most 1280 pixels a side")
        case .half: return L("Immagini a metà delle dimensioni", "Images at half their size")
        case .pdf: return L("PDF con le immagini compresse e ridotte per lo schermo", "PDFs with images compressed and scaled for screen")
        }
    }

    var forPDF: Bool { self == .pdf }

    static func offered(for kinds: Set<FileKind>) -> [Reduction] {
        allCases.filter { $0.forPDF ? kinds.contains(.pdf) : kinds.contains(.image) }
    }
}

/// What the tools row can do with the files on the shelf.
enum FileAction {
    case merge, split, text, zip
    case convert(FileFormat)
    case reduce(Reduction)

    var progress: String {
        switch self {
        case .merge: return L("Unisco in un PDF…", "Merging into one PDF…")
        case .split: return L("Divido le pagine…", "Splitting the pages…")
        case .text: return L("Estraggo il testo…", "Extracting the text…")
        case .zip: return L("Creo l'archivio…", "Creating the archive…")
        case .convert(let format): return L("Converto in \(format.title)…", "Converting to \(format.title)…")
        case .reduce: return L("Riduco…", "Reducing…")
        }
    }
}

/// How a run went, for the banner.
struct FileOutcome {
    let ok: Bool
    let title: String
    let detail: String
    let files: [URL]
}

struct FileToolError: Error {}

/// Conversions, merges and reductions. Results go to the Downloads folder, never over the originals.
enum FileTools {
    static var downloads: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }

    /// A name in the folder that is not taken yet: "name.ext", then "name 2.ext" and so on.
    static func free(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var url = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(number)" + (ext.isEmpty ? "" : ".\(ext)"))
            number += 1
        }
        return url
    }

    static func stem(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    static func size(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    static var stamp: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }

    // MARK: Images

    /// The image upright (EXIF orientation applied), its longer side scaled and capped.
    static func image(_ url: URL, scale: Double = 1, maxPixels: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        var side = Int(Double(max(width, height)) * scale)
        if let maxPixels { side = min(side, maxPixels) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(side, 1),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func write(_ image: CGImage, as format: FileFormat, to url: URL, quality: Double = 0.85) throws {
        // JPEG has no transparency: transparent areas become white instead of black.
        let image = format == .jpeg ? (flattened(image) ?? image) : image
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw FileToolError()
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FileToolError() }
    }

    static func flattened(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// An A4 page, turned to follow the image, with the image fitted and centred on it.
    static func page(for image: CGImage) -> PDFPage? {
        let landscape = image.width > image.height
        let box = CGRect(x: 0, y: 0, width: landscape ? 842 : 595, height: landscape ? 595 : 842)
        let picture = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        return PDFPage(image: picture, options: [.mediaBox: NSValue(rect: box), .compressionQuality: 0.8])
    }

    // MARK: PDF

    /// A page as an image, at twice the resolution of the screen points (144 dpi), on white.
    static func render(_ page: PDFPage, scale: CGFloat = 2) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        let turned = page.rotation % 180 != 0
        let width = Int(((turned ? box.height : box.width) * scale).rounded())
        let height = Int(((turned ? box.width : box.height) * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }

    static func open(_ url: URL) throws -> PDFDocument {
        // A password-protected PDF cannot be read without its password.
        guard let document = PDFDocument(url: url), !document.isLocked else { throw FileToolError() }
        return document
    }

    /// PDFs and images, in order, as one PDF. Returns how many sources could not be read.
    @discardableResult
    static func merge(_ sources: [URL], to output: URL) throws -> Int {
        let merged = PDFDocument()
        var skipped = 0
        for url in sources {
            if FileKind(url) == .pdf, let document = try? open(url) {
                for index in 0..<document.pageCount {
                    if let page = document.page(at: index)?.copy() as? PDFPage { merged.insert(page, at: merged.pageCount) }
                }
            } else if let picture = image(url), let page = page(for: picture) {
                merged.insert(page, at: merged.pageCount)
            } else {
                skipped += 1
            }
        }
        guard merged.pageCount > 0, merged.write(to: output) else { throw FileToolError() }
        return skipped
    }

    /// Every page as a PDF of its own, in a new folder.
    static func split(_ url: URL, into folder: URL) throws {
        let document = try open(url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index)?.copy() as? PDFPage else { continue }
            let single = PDFDocument()
            single.insert(page, at: 0)
            single.write(to: folder.appendingPathComponent("\(stem(url)) - \(index + 1).pdf"))
        }
    }

    /// The pages as images: one file for a single page, a folder for more.
    static func pages(_ url: URL, as format: FileFormat, in folder: URL) throws -> URL {
        let document = try open(url)
        guard document.pageCount > 0 else { throw FileToolError() }
        if document.pageCount == 1 {
            let output = free("\(stem(url)).\(format.ext)", in: folder)
            guard let page = document.page(at: 0), let picture = render(page) else { throw FileToolError() }
            try write(picture, as: format, to: output)
            return output
        }
        let subfolder = free("\(stem(url)) - \(format.title)", in: folder)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index), let picture = render(page) else { continue }
            try write(picture, as: format, to: subfolder.appendingPathComponent("\(stem(url)) - \(index + 1).\(format.ext)"))
        }
        return subfolder
    }

    /// Images re-encoded as JPEG and scaled for the screen.
    static func compress(_ url: URL, to output: URL) throws {
        let document = try open(url)
        guard document.write(to: output, withOptions: [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]) else {
            throw FileToolError()
        }
    }

    /// The text of a PDF; for scanned pages with no text, what Live Text reads on them.
    static func text(ofPDF url: URL) throws -> String {
        let document = try open(url)
        if let string = document.string, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return string }
        return (0..<document.pageCount).compactMap { document.page(at: $0).flatMap { render($0) }.map(recognize) }
            .joined(separator: "\n\n")
    }

    /// Text recognised in an image, on this Mac.
    static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    // MARK: Documents

    /// The text system reads web pages only on the main thread, so documents are always read there.
    @MainActor
    static func attributed(_ url: URL) throws -> NSAttributedString {
        let type = FileKind.documentTypes[url.pathExtension.lowercased()]
        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        if let type { options[.documentType] = type }
        if type == .plain {
            options[.characterEncoding] = String.Encoding.utf8.rawValue
            if let text = try? NSAttributedString(url: url, options: options, documentAttributes: nil) { return text }
            options[.characterEncoding] = nil
        }
        return try NSAttributedString(url: url, options: options, documentAttributes: nil)
    }

    @MainActor
    static func write(_ text: NSAttributedString, as format: FileFormat, to url: URL) throws {
        let types: [FileFormat: NSAttributedString.DocumentType] = [.docx: .officeOpenXML, .rtf: .rtf, .txt: .plain]
        guard let type = types[format] else { throw FileToolError() }
        var attributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: type]
        if type == .plain { attributes[.characterEncoding] = String.Encoding.utf8.rawValue }
        let data = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: attributes)
        try data.write(to: url)
    }

    /// A document laid out on A4 pages with 2 cm margins, as a PDF.
    @MainActor
    static func documentPDF(_ url: URL, to output: URL) throws {
        let text = try attributed(url)
        let paper = NSSize(width: 595, height: 842)
        let margin: CGFloat = 56
        let info = NSPrintInfo()
        info.paperSize = paper
        info.topMargin = margin
        info.bottomMargin = margin
        info.leftMargin = margin
        info.rightMargin = margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let width = paper.width - 2 * margin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: paper.height - 2 * margin))
        // Dark text on white paper whatever the system appearance.
        view.appearance = NSAppearance(named: .aqua)
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.maxSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.textStorage?.setAttributedString(text)
        if let container = view.textContainer { view.layoutManager?.ensureLayout(for: container) }
        view.sizeToFit()
        let operation = NSPrintOperation.pdfOperation(with: view, inside: view.bounds, toPath: output.path, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run(), FileManager.default.fileExists(atPath: output.path) else { throw FileToolError() }
    }

    // MARK: Archives

    /// A ZIP archive the Finder and every other system can open.
    static func zip(_ items: [URL], to output: URL) throws {
        if items.count == 1 {
            guard runTool("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", items[0].path, output.path], timeout: 600).status == 0 else {
                throw FileToolError()
            }
            return
        }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("notchdeck-zip-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        // Copies on APFS are clones: they take no time and no space.
        for url in items { try fm.copyItem(at: url, to: free(url.lastPathComponent, in: staging)) }
        guard runTool("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", staging.path, output.path], timeout: 600).status == 0 else {
            throw FileToolError()
        }
    }

    // MARK: Running an action

    private static func background<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) { try work() }.value
    }

    /// Runs an action on the files and saves what comes out in Downloads.
    @MainActor
    static func perform(_ action: FileAction, on items: [URL]) async -> FileOutcome {
        let folder = downloads
        var outputs: [URL] = []
        var failed = 0
        var skipped = 0
        var before: Int64 = 0

        switch action {
        case .merge:
            let output = free(L("PDF unito", "Merged PDF") + " \(stamp).pdf", in: folder)
            var sources: [URL] = []
            var temporary: [URL] = []
            for url in items {
                switch FileKind(url) {
                case .pdf, .image: sources.append(url)
                case .document:
                    let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("notchdeck-\(UUID().uuidString).pdf")
                    if (try? documentPDF(url, to: pdf)) != nil {
                        sources.append(pdf)
                        temporary.append(pdf)
                    } else {
                        failed += 1
                    }
                case .other: skipped += 1
                }
            }
            defer { temporary.forEach { try? FileManager.default.removeItem(at: $0) } }
            let sourceList = sources
            if let unread = try? await background({ try merge(sourceList, to: output) }) {
                failed += unread
                outputs.append(output)
            } else {
                failed += sources.count
            }

        case .zip:
            let name = items.count == 1 ? "\(items[0].lastPathComponent).zip" : L("Archivio", "Archive") + " \(stamp).zip"
            let output = free(name, in: folder)
            if (try? await background({ try zip(items, to: output) })) != nil { outputs.append(output) } else { failed = items.count }

        default:
            for url in items {
                let kind = FileKind(url)
                do {
                    guard let output = try await single(action, url, kind, in: folder) else { skipped += 1; continue }
                    outputs.append(output)
                    before += size(url)
                } catch {
                    failed += 1
                }
            }
        }

        return outcome(action, outputs: outputs, failed: failed, skipped: skipped, before: before)
    }

    /// One file through a per-file action; nil when the action does not apply to it.
    @MainActor
    private static func single(_ action: FileAction, _ url: URL, _ kind: FileKind, in folder: URL) async throws -> URL? {
        let name = stem(url)
        switch (action, kind) {
        case (.convert(let format), .image) where format.isImage:
            let output = free("\(name).\(format.ext)", in: folder)
            try await background {
                guard let picture = image(url) else { throw FileToolError() }
                try write(picture, as: format, to: output, quality: 0.9)
            }
            return output
        case (.convert(.pdf), .image):
            let output = free("\(name).pdf", in: folder)
            try await background { try merge([url], to: output) }
            return output
        case (.convert(let format), .pdf) where format.isImage:
            return try await background { try pages(url, as: format, in: folder) }
        case (.convert(.txt), .pdf), (.text, .pdf):
            let output = free("\(name).txt", in: folder)
            try await background { try text(ofPDF: url).write(to: output, atomically: true, encoding: .utf8) }
            return output
        case (.text, .image):
            let output = free("\(name).txt", in: folder)
            try await background {
                guard let picture = image(url) else { throw FileToolError() }
                try recognize(picture).write(to: output, atomically: true, encoding: .utf8)
            }
            return output
        case (.convert(.pdf), .document):
            let output = free("\(name).pdf", in: folder)
            try documentPDF(url, to: output)
            return output
        case (.convert(let format), .document) where [.docx, .rtf, .txt].contains(format):
            guard url.pathExtension.lowercased() != format.ext else { return nil }
            let output = free("\(name).\(format.ext)", in: folder)
            try write(try attributed(url), as: format, to: output)
            return output
        case (.text, .document):
            guard url.pathExtension.lowercased() != "txt" else { return nil }
            let output = free("\(name).txt", in: folder)
            try attributed(url).string.write(to: output, atomically: true, encoding: .utf8)
            return output
        case (.split, .pdf):
            let output = free("\(name) - " + L("pagine", "pages"), in: folder)
            try await background { try split(url, into: output) }
            return output
        case (.reduce(.pdf), .pdf):
            let output = free("\(name) (" + L("ridotto", "reduced") + ").pdf", in: folder)
            try await background { try compress(url, to: output) }
            return output
        case (.reduce(let reduction), .image) where !reduction.forPDF:
            let format: FileFormat = reduction == .light ? .jpeg : FileFormat.imageFormat(of: url)
            let label: String
            switch reduction {
            case .light: label = L("leggera", "light")
            case .max2048: label = "2048 px"
            case .max1280: label = "1280 px"
            default: label = "50%"
            }
            let output = free("\(name) (\(label)).\(format.ext)", in: folder)
            try await background {
                let picture: CGImage?
                switch reduction {
                case .max2048: picture = image(url, maxPixels: 2048)
                case .max1280: picture = image(url, maxPixels: 1280)
                case .half: picture = image(url, scale: 0.5)
                default: picture = image(url)
                }
                guard let picture else { throw FileToolError() }
                try write(picture, as: format, to: output, quality: reduction == .light ? 0.6 : 0.85)
            }
            return output
        default:
            return nil
        }
    }

    private static func outcome(_ action: FileAction, outputs: [URL], failed: Int, skipped: Int, before: Int64) -> FileOutcome {
        var notes: [String] = []
        if failed > 0 { notes.append(L("\(failed) non riusciti", "\(failed) failed")) }
        if skipped > 0 { notes.append(L("\(skipped) saltati: formato non adatto", "\(skipped) skipped: format does not apply")) }
        guard !outputs.isEmpty else {
            return FileOutcome(ok: false, title: L("Nessun file creato", "No file created"),
                               detail: notes.isEmpty ? L("Nessun file adatto", "No suitable file") : notes.joined(separator: " · "), files: [])
        }
        let title = outputs.count == 1 ? L("\(outputs[0].lastPathComponent) in Download", "\(outputs[0].lastPathComponent) in Downloads")
                                       : L("\(outputs.count) file salvati in Download", "\(outputs.count) files saved to Downloads")
        var detail = L("Selezionati sullo shelf, pronti da condividere", "Selected on the shelf, ready to share")
        if case .reduce = action, before > 0 {
            let after = outputs.reduce(Int64(0)) { $0 + size($1) }
            let saved = before > 0 ? Int((1 - Double(after) / Double(before)) * 100) : 0
            detail = ByteCountFormatter.string(fromByteCount: before, countStyle: .file) + " → "
                + ByteCountFormatter.string(fromByteCount: after, countStyle: .file)
                + (saved > 0 ? " (−\(saved)%)" : " · " + L("già ottimizzati", "already optimised"))
        }
        if !notes.isEmpty { detail = notes.joined(separator: " · ") + " · " + detail }
        return FileOutcome(ok: failed == 0, title: title, detail: detail, files: outputs)
    }
}
