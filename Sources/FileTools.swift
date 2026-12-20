import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// What a file on the shelf is, as far as the file tools are concerned.
enum FileKind: Hashable {
    case pdf, image, document, archive, other

    /// Text documents the macOS text system reads: Word, RTF, OpenDocument, web pages and plain text.
    static let documentTypes: [String: NSAttributedString.DocumentType] = [
        "docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument,
        "html": .html, "htm": .html, "txt": .plain, "text": .plain, "md": .plain,
    ]
    /// Archives the system's tar (libarchive) can extract.
    static let archiveExtensions: Set<String> = ["zip", "tar", "tgz", "gz", "tbz", "bz2", "txz", "xz", "7z", "rar", "cpio", "xar"]

    init(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            self = .other
        } else if ext == "pdf" {
            self = .pdf
        } else if Self.documentTypes[ext] != nil {
            self = .document
        } else if Self.archiveExtensions.contains(ext) {
            self = .archive
        } else if let type = UTType(filenameExtension: ext), type.conforms(to: .image), ext != "svg" {
            self = .image
        } else {
            self = .other
        }
    }

    /// Can become pages of a PDF.
    var mergeable: Bool { self == .pdf || self == .image || self == .document }
}

/// A format a file can be converted to.
enum FileFormat: String, CaseIterable, Identifiable {
    case png, jpeg, heic, tiff, gif, bmp, pdf, docx, rtf, txt, html
    var id: String { rawValue }

    var ext: String { self == .jpeg ? "jpg" : rawValue }

    var title: String {
        switch self {
        case .docx: return "Word"
        case .txt: return L("Testo", "Text")
        default: return rawValue.uppercased()
        }
    }

    var isImage: Bool { [.png, .jpeg, .heic, .tiff, .gif, .bmp].contains(self) }

    var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        case .gif: return .gif
        case .bmp: return .bmp
        case .pdf: return .pdf
        case .docx: return UTType("org.openxmlformats.wordprocessingml.document") ?? .data
        case .rtf: return .rtf
        case .txt: return .plainText
        case .html: return .html
        }
    }

    /// The image format a file already has, to keep it when only the pixels change.
    static func imageFormat(of url: URL) -> FileFormat {
        switch url.pathExtension.lowercased() {
        case "png": return .png
        case "heic", "heif": return .heic
        case "tif", "tiff": return .tiff
        case "gif": return .gif
        case "bmp": return .bmp
        default: return .jpeg
        }
    }

    var documentType: NSAttributedString.DocumentType? {
        switch self {
        case .docx: return .officeOpenXML
        case .rtf: return .rtf
        case .txt: return .plain
        case .html: return .html
        default: return nil
        }
    }
}

/// How big an image should become.
enum ImageSize: Hashable {
    case longest(Int)
    case scale(Int)

    var title: String {
        switch self {
        case .longest(let pixels): return "\(pixels) px"
        case .scale(let percent): return "\(percent)%"
        }
    }
}

/// Which pages to take from a PDF.
enum PageSet: Hashable {
    case first, last, odd, even
    /// Pages and ranges as people write them: "1-3, 5, 8-".
    case list(String)

    func indices(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        switch self {
        case .first: return [0]
        case .last: return [count - 1]
        case .odd: return Array(stride(from: 0, to: count, by: 2))
        case .even: return Array(stride(from: 1, to: count, by: 2))
        case .list(let text):
            var result: [Int] = []
            for part in text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }) {
                let bounds = part.split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
                let from: Int?, to: Int?
                if bounds.count == 1 {
                    from = bounds[0]; to = bounds[0]
                } else if bounds.count == 2 {
                    from = bounds[0] ?? 1; to = bounds[1] ?? count
                } else {
                    continue
                }
                guard let from, let to else { continue }
                let low = max(1, min(from, to)), high = min(count, max(from, to))
                if low <= high { result += (low...high).map { $0 - 1 } }
            }
            return result
        }
    }
}

/// What the tools can do with the files on the shelf.
enum FileAction {
    // Any file that can become pages
    case merge
    // PDF
    case split, compressPDF, pdfText
    case pdfImages(FileFormat)
    case rotatePDF(Int)
    case extractPages(PageSet)
    case protect(String), unlock(String)
    // Images
    case convertImage(FileFormat)
    case resize(ImageSize)
    case lighten, ocr, stripMetadata
    case rotateImage(Int)
    case flip(horizontal: Bool)
    // Documents
    case convertDocument(FileFormat)
    // Any file
    case zip, unarchive, duplicate
    case rename(String, dated: Bool)

    /// The kind of file the action works on; nil for any file.
    var kind: FileKind? {
        switch self {
        case .merge, .zip, .duplicate, .rename: return nil
        case .split, .compressPDF, .pdfText, .pdfImages, .rotatePDF, .extractPages, .protect, .unlock: return .pdf
        case .convertImage, .resize, .lighten, .ocr, .stripMetadata, .rotateImage, .flip: return .image
        case .convertDocument: return .document
        case .unarchive: return .archive
        }
    }

    /// Reports how much lighter the files became.
    var weighs: Bool {
        switch self {
        case .compressPDF, .resize, .lighten, .convertImage: return true
        default: return false
        }
    }

    var progress: String {
        switch self {
        case .merge: return L("Unisco in un PDF…", "Merging into one PDF…")
        case .split: return L("Divido le pagine…", "Splitting the pages…")
        case .compressPDF, .lighten: return L("Riduco il peso…", "Making them lighter…")
        case .pdfText, .ocr: return L("Leggo il testo…", "Reading the text…")
        case .pdfImages: return L("Esporto le pagine…", "Exporting the pages…")
        case .rotatePDF, .rotateImage: return L("Ruoto…", "Rotating…")
        case .extractPages: return L("Estraggo le pagine…", "Extracting the pages…")
        case .protect: return L("Proteggo con password…", "Adding the password…")
        case .unlock: return L("Tolgo la password…", "Removing the password…")
        case .convertImage(let format), .convertDocument(let format): return L("Converto in \(format.title)…", "Converting to \(format.title)…")
        case .resize: return L("Ridimensiono…", "Resizing…")
        case .stripMetadata: return L("Tolgo metadati e posizione…", "Removing metadata and location…")
        case .flip: return L("Rifletto…", "Flipping…")
        case .zip: return L("Creo l'archivio…", "Creating the archive…")
        case .unarchive: return L("Estraggo l'archivio…", "Extracting the archive…")
        case .duplicate: return L("Duplico…", "Duplicating…")
        case .rename: return L("Rinomino…", "Renaming…")
        }
    }
}

/// How a run went, for the banner.
struct FileOutcome {
    let ok: Bool
    let title: String
    let detail: String
    let files: [URL]
    /// Files the action renamed: old address, new address.
    var renamed: [URL: URL] = [:]
}

struct FileToolError: Error {}

/// Conversions, merges and reductions. Results go to the Downloads folder, never over the originals;
/// only renaming changes the files themselves, and duplicates sit next to them as in the Finder.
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
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize { return Int64(size) }
        // A folder weighs what its files weigh.
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker { total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }

    static func day() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    static var stamp: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }

    // MARK: Images

    static func pixelSize(_ url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    /// The image upright (EXIF orientation applied), its longer side scaled and capped. Never enlarged.
    static func image(_ url: URL, size: ImageSize? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let pixels = pixelSize(url) else { return nil }
        let longest = max(pixels.width, pixels.height)
        var side = longest
        switch size {
        case .longest(let limit): side = min(longest, limit)
        case .scale(let percent): side = longest * percent / 100
        case nil: break
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(side, 1),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Writes the image with no metadata at all: no camera, no date, no location.
    static func write(_ image: CGImage, as format: FileFormat, to url: URL, quality: Double = 0.85) throws {
        // JPEG and BMP have no transparency: transparent areas become white instead of black.
        let image = format == .jpeg || format == .bmp ? (flattened(image) ?? image) : image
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

    /// Turned clockwise by quarter turns, and mirrored.
    static func transformed(_ image: CGImage, quarterTurns: Int = 0, flipHorizontal: Bool = false, flipVertical: Bool = false) -> CGImage? {
        let turns = ((quarterTurns % 4) + 4) % 4
        let width = turns % 2 == 1 ? image.height : image.width
        let height = turns % 2 == 1 ? image.width : image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        // Quartz turns counter-clockwise for positive angles.
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.scaleBy(x: flipHorizontal ? -1 : 1, y: flipVertical ? -1 : 1)
        context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                       width: CGFloat(image.width), height: CGFloat(image.height)))
        return context.makeImage()
    }

    /// An A4 page, turned to follow the image, with the image fitted and centred on it.
    static func page(for image: CGImage) -> PDFPage? {
        let landscape = image.width > image.height
        let box = CGRect(x: 0, y: 0, width: landscape ? 842 : 595, height: landscape ? 595 : 842)
        let picture = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        return PDFPage(image: picture, options: [.mediaBox: NSValue(rect: box), .compressionQuality: 0.8])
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

    // MARK: PDF

    /// A page as an image, at twice the resolution of its points (144 dpi), on white.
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

    static func open(_ url: URL, password: String? = nil) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw FileToolError() }
        if document.isLocked, !(password.map { document.unlock(withPassword: $0) } ?? false) { throw FileToolError() }
        return document
    }

    static func pageCount(_ url: URL) -> Int? { PDFDocument(url: url)?.pageCount }

    /// The chosen pages, copied into a new document with no password.
    static func copy(_ document: PDFDocument, pages: [Int]? = nil, turn: Int = 0) -> PDFDocument {
        let result = PDFDocument()
        for index in pages ?? Array(0..<document.pageCount) {
            guard let page = document.page(at: index)?.copy() as? PDFPage else { continue }
            if turn != 0 { page.rotation = ((page.rotation + turn) % 360 + 360) % 360 }
            result.insert(page, at: result.pageCount)
        }
        return result
    }

    static func save(_ document: PDFDocument, to url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        guard document.pageCount > 0, document.write(to: url, withOptions: options) else { throw FileToolError() }
    }

    /// PDFs and images, in order, as one PDF. Returns how many sources could not be read.
    @discardableResult
    static func merge(_ sources: [URL], to output: URL) throws -> Int {
        let merged = PDFDocument()
        var unread = 0
        for url in sources {
            if FileKind(url) == .pdf, let document = try? open(url) {
                for index in 0..<document.pageCount {
                    if let page = document.page(at: index)?.copy() as? PDFPage { merged.insert(page, at: merged.pageCount) }
                }
            } else if let picture = image(url), let page = page(for: picture) {
                merged.insert(page, at: merged.pageCount)
            } else {
                unread += 1
            }
        }
        try save(merged, to: output)
        return unread
    }

    /// Every page as a PDF of its own, in a new folder.
    static func split(_ url: URL, into folder: URL) throws {
        let document = try open(url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<document.pageCount {
            try save(copy(document, pages: [index]), to: folder.appendingPathComponent("\(stem(url)) - \(index + 1).pdf"))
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

    /// The text of a PDF; for scanned pages with no text, what Live Text reads on them.
    static func text(ofPDF url: URL) throws -> String {
        let document = try open(url)
        if let string = document.string, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return string }
        return (0..<document.pageCount).compactMap { document.page(at: $0).flatMap { render($0) }.map(recognize) }
            .joined(separator: "\n\n")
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
        guard let type = format.documentType else { throw FileToolError() }
        var attributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: type]
        if type == .plain || type == .html { attributes[.characterEncoding] = String.Encoding.utf8.rawValue }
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

    /// ZIP, tar, gzip, 7z, RAR and the like, into a new folder.
    static func unarchive(_ url: URL, into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard runTool("/usr/bin/tar", ["-xf", url.path, "-C", folder.path], timeout: 600).status == 0 else {
            try? FileManager.default.removeItem(at: folder)
            throw FileToolError()
        }
    }

    // MARK: Running an action

    private static func background<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) { try work() }.value
    }

    /// Runs an action on the files and saves what comes out in Downloads.
    @MainActor
    static func perform(_ action: FileAction, on all: [URL]) async -> FileOutcome {
        let folder = downloads
        let items = all.filter { action.kind == nil || FileKind($0) == action.kind }
        var outputs: [URL] = []
        var renamed: [URL: URL] = [:]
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
                default: skipped += 1
                }
            }
            let sourceList = sources
            if !sourceList.isEmpty, let unread = try? await background({ try merge(sourceList, to: output) }) {
                failed += unread
                outputs.append(output)
            } else {
                failed += sources.count
            }
            temporary.forEach { try? FileManager.default.removeItem(at: $0) }

        case .zip:
            let name = items.count == 1 ? "\(items[0].lastPathComponent).zip" : L("Archivio", "Archive") + " \(stamp).zip"
            let output = free(name, in: folder)
            if (try? await background({ try zip(items, to: output) })) != nil { outputs.append(output) } else { failed = items.count }

        case .rename(let base, let dated):
            let name = base.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
            guard !name.isEmpty else { break }
            let digits = String(items.count).count
            let prefix = dated ? "\(name) \(day())" : name
            for (index, url) in items.enumerated() {
                let number = String(repeating: "0", count: max(0, digits - String(index + 1).count)) + String(index + 1)
                let ext = url.pathExtension
                let target = free("\(prefix) \(number)" + (ext.isEmpty ? "" : ".\(ext)"), in: url.deletingLastPathComponent())
                do {
                    try FileManager.default.moveItem(at: url, to: target)
                    renamed[url] = target
                    outputs.append(target)
                } catch {
                    failed += 1
                }
            }

        default:
            for url in items {
                do {
                    guard let output = try await single(action, url, in: folder) else { skipped += 1; continue }
                    outputs.append(output)
                    before += size(url)
                } catch {
                    failed += 1
                }
            }
        }

        if items.isEmpty { skipped = all.count }
        var result = outcome(action, outputs: outputs, failed: failed, skipped: skipped, before: before)
        result.renamed = renamed
        return result
    }

    /// One file through a per-file action; nil when the action does not apply to it.
    @MainActor
    private static func single(_ action: FileAction, _ url: URL, in folder: URL) async throws -> URL? {
        let name = stem(url)
        let ext = url.pathExtension.lowercased()
        let sameFormat = FileFormat.imageFormat(of: url)

        /// An image through a change of pixels, saved in its own format unless told otherwise.
        func pixels(_ suffix: String, format: FileFormat? = nil, quality: Double = 0.9,
                    _ change: @escaping (CGImage) -> CGImage?, size: ImageSize? = nil) async throws -> URL {
            let format = format ?? sameFormat
            let output = free("\(name)\(suffix).\(format.ext)", in: folder)
            try await background {
                guard let picture = image(url, size: size), let changed = change(picture) else { throw FileToolError() }
                try write(changed, as: format, to: output, quality: quality)
            }
            return output
        }

        switch action {
        // PDF
        case .split:
            let output = free("\(name) - " + L("pagine", "pages"), in: folder)
            try await background { try split(url, into: output) }
            return output
        case .compressPDF:
            let output = free("\(name) (" + L("ridotto", "reduced") + ").pdf", in: folder)
            try await background {
                try save(try open(url), to: output, options: [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true])
            }
            return output
        case .pdfText:
            let output = free("\(name).txt", in: folder)
            try await background { try text(ofPDF: url).write(to: output, atomically: true, encoding: .utf8) }
            return output
        case .pdfImages(let format):
            return try await background { try pages(url, as: format, in: folder) }
        case .rotatePDF(let degrees):
            let output = free("\(name) (" + L("ruotato", "rotated") + ").pdf", in: folder)
            try await background { try save(copy(try open(url), turn: degrees), to: output) }
            return output
        case .extractPages(let set):
            let output = free("\(name) (" + L("pagine", "pages") + ").pdf", in: folder)
            try await background {
                let document = try open(url)
                let chosen = set.indices(count: document.pageCount)
                guard !chosen.isEmpty else { throw FileToolError() }
                try save(copy(document, pages: chosen), to: output)
            }
            return output
        case .protect(let password):
            guard !password.isEmpty else { return nil }
            let output = free("\(name) (" + L("protetto", "protected") + ").pdf", in: folder)
            try await background {
                try save(try open(url), to: output, options: [.userPasswordOption: password, .ownerPasswordOption: password])
            }
            return output
        case .unlock(let password):
            let output = free("\(name) (" + L("sbloccato", "unlocked") + ").pdf", in: folder)
            try await background { try save(copy(try open(url, password: password)), to: output) }
            return output

        // Images
        case .convertImage(let format) where format == .pdf:
            let output = free("\(name).pdf", in: folder)
            try await background { try merge([url], to: output) }
            return output
        case .convertImage(let format):
            if format == sameFormat && ext != "jpeg" && ext != "jpg" { return nil }
            if format == .jpeg && (ext == "jpg" || ext == "jpeg") { return nil }
            return try await pixels("", format: format, { $0 })
        case .resize(let size):
            return try await pixels(" (\(size.title))", quality: 0.85, { $0 }, size: size)
        case .lighten:
            return try await pixels(" (" + L("leggera", "light") + ")", format: .jpeg, quality: 0.6, { $0 }, size: .longest(3000))
        case .rotateImage(let turns):
            return try await pixels(" (" + L("ruotata", "rotated") + ")") { transformed($0, quarterTurns: turns) }
        case .flip(let horizontal):
            return try await pixels(" (" + L("riflessa", "flipped") + ")") {
                transformed($0, flipHorizontal: horizontal, flipVertical: !horizontal)
            }
        case .stripMetadata:
            return try await pixels(" (" + L("pulita", "clean") + ")", quality: 0.92, { $0 })
        case .ocr:
            let output = free("\(name).txt", in: folder)
            try await background {
                guard let picture = image(url) else { throw FileToolError() }
                try recognize(picture).write(to: output, atomically: true, encoding: .utf8)
            }
            return output

        // Documents
        case .convertDocument(let format) where format == .pdf:
            let output = free("\(name).pdf", in: folder)
            try documentPDF(url, to: output)
            return output
        case .convertDocument(let format):
            guard ext != format.ext, !(format == .html && ext == "htm") else { return nil }
            let output = free("\(name).\(format.ext)", in: folder)
            try write(try attributed(url), as: format, to: output)
            return output

        // Any file
        case .unarchive:
            var base = name
            if base.lowercased().hasSuffix(".tar") { base = String(base.dropLast(4)) }
            let output = free(base, in: folder)
            try await background { try unarchive(url, into: output) }
            return output
        case .duplicate:
            let output = free("\(name) " + L("copia", "copy") + (ext.isEmpty ? "" : ".\(url.pathExtension)"), in: url.deletingLastPathComponent())
            try await background { try FileManager.default.copyItem(at: url, to: output) }
            return output

        case .merge, .zip, .rename:
            return nil
        }
    }

    private static func outcome(_ action: FileAction, outputs: [URL], failed: Int, skipped: Int, before: Int64) -> FileOutcome {
        var notes: [String] = []
        if failed > 0 { notes.append(L("\(failed) non riusciti", "\(failed) failed")) }
        if skipped > 0 { notes.append(L("\(skipped) saltati: non adatti", "\(skipped) skipped: not suitable")) }
        guard let first = outputs.first else {
            return FileOutcome(ok: false, title: L("Nessun file creato", "No file created"),
                               detail: notes.isEmpty ? L("Nessun file adatto", "No suitable file") : notes.joined(separator: " · "), files: [])
        }
        let title: String
        if case .rename = action {
            title = L("\(outputs.count) file rinominati", "\(outputs.count) files renamed")
        } else {
            title = outputs.count == 1 ? first.lastPathComponent : L("\(outputs.count) file creati", "\(outputs.count) files created")
        }
        var details = notes
        if action.weighs, before > 0 {
            let after = outputs.reduce(Int64(0)) { $0 + size($1) }
            let saved = Int((1 - Double(after) / Double(before)) * 100)
            details.append(ByteCountFormatter.string(fromByteCount: before, countStyle: .file) + " → "
                           + ByteCountFormatter.string(fromByteCount: after, countStyle: .file)
                           + (saved > 0 ? " (−\(saved)%)" : ""))
        }
        let place = FileManager.default.displayName(atPath: first.deletingLastPathComponent().path)
        details.append(L("in \(place), selezionati sullo shelf", "in \(place), selected on the shelf"))
        return FileOutcome(ok: failed == 0, title: title, detail: details.joined(separator: " · "), files: outputs)
    }
}
