#if DEBUG
import SwiftUI

// Offline fixture exercises the same frame decoder used by keyboard tiles.
struct AnimationPreviewFixture: View {
    @State private var reduceMotion = false
    private let data = Data(base64Encoded: "R0lGODlhJAAkAIEAAKx06AAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQAPAAAACwAAAAAJAAkAAAIPAABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqTJkyhTqlzJsqXLlzBjyqwYEAAh+QQBPAABACwAAAAAJAAkAIFjvMwAAAAAAAAAAAAIPAABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqTJkyhTqlzJsqXLlzBjyqwYEAA7")!
    var body: some View {
        VStack {
            AnimatedThumbnail(url: nil, data: data, active: true, reduceMotion: reduceMotion, reportsDisplayedFrames: true)
                .frame(width: 100, height: 100)
            Button("Toggle Reduce Motion") { reduceMotion.toggle() }
        }
    }
}
#endif
