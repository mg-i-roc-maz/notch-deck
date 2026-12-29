import AppKit
import PDFKit

/// Check the Shelf file tools: images, PDFs, page choices and archives.
func testFileTools() {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("notchdeck-files-\(getpid())")
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    func at(_ name: String) -> URL { dir.appendingPathComponent(name) }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
    let red = context.makeImage()!
    try! FileTools.write(red, as: .png, to: at("red.png"))
    try! FileTools.write(red, as: .jpeg, to: at("red.jpg"))
    precondition(FileKind(at("red.png")) == .image && FileKind(at("a.docx")) == .document && FileKind(at("a.tar.gz")) == .archive)
    precondition(FileTools.pixelSize(at("red.jpg"))!.width == 400)
    precondition(FileTools.image(at("red.png"), size: .scale(50))!.width == 200)
    precondition(FileTools.image(at("red.png"), size: .longest(100))!.height == 50)
    precondition(FileTools.image(at("red.png"), size: .longest(4000))!.width == 400, "never enlarged")
    let turned = FileTools.transformed(red, quarterTurns: 1)!
    precondition(turned.width == 200 && turned.height == 400)
    precondition(FileTools.free("red.png", in: dir).lastPathComponent == "red 2.png")
    try! FileTools.merge([at("red.png")], to: at("one.pdf"))
    let unread = try! FileTools.merge([at("red.png"), at("one.pdf"), at("red.jpg"), at("missing.png")], to: at("merged.pdf"))
    precondition(unread == 1 && FileTools.pageCount(at("merged.pdf")) == 3)
    precondition(PageSet.list("1-3, 5, 8-").indices(count: 9) == [0, 1, 2, 4, 7, 8])
    precondition(PageSet.list("4-2, 40").indices(count: 5) == [1, 2, 3])
    precondition(PageSet.odd.indices(count: 5) == [0, 2, 4] && PageSet.even.indices(count: 5) == [1, 3] && PageSet.last.indices(count: 5) == [4])
    try! FileTools.split(at("merged.pdf"), into: at("split"))
    precondition(try! fm.contentsOfDirectory(atPath: at("split").path).count == 3)
    let document = try! FileTools.open(at("merged.pdf"))
    let rotated = FileTools.copy(document, pages: [1], turn: -90)
    precondition(rotated.pageCount == 1 && rotated.page(at: 0)!.rotation == 270)
    try! FileTools.save(document, to: at("locked.pdf"), options: [.userPasswordOption: "pw", .ownerPasswordOption: "pw"])
    precondition((try? FileTools.open(at("locked.pdf"))) == nil)
    precondition((try? FileTools.open(at("locked.pdf"), password: "pw"))?.pageCount == 3)
    let page = FileTools.render(document.page(at: 0)!)!
    precondition(page.width > page.height, "a wide image gets a landscape page")
    let exported = try! FileTools.pages(at("merged.pdf"), as: .png, in: dir)
    precondition(try! fm.contentsOfDirectory(atPath: exported.path).count == 3)
    try! FileTools.zip([at("red.png"), at("red.jpg")], to: at("both.zip"))
    try! FileTools.unarchive(at("both.zip"), into: at("out"))
    precondition(fm.fileExists(atPath: at("out/red.png").path) && fm.fileExists(atPath: at("out/red.jpg").path))
    print("File tools ok")
}
