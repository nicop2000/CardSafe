import SwiftUI

enum PDFPage {
    /// One page as a PDF. The origin is at the top left on both platforms, and text is drawn into the same context.
    static func draw(_ page: CGRect, _ content: (CGContext) -> Void) -> Data {
        #if os(macOS)
        let data = NSMutableData()
        var box = page
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return Data()
        }
        context.beginPDFPage(nil)
        context.translateBy(x: 0, y: page.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        content(context)
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        return data as Data
        #else
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            content(context.cgContext)
        }
        #endif
    }
}
