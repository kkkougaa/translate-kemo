import ImageIO
import PhotosUI
import SwiftUI
import UIKit

// 설정 → 키보드 → 키보드 모양: 키캡에 까는 사진 (KeyPhoto). 사진을 고르면 자판 모양 틀에 맞춰 자른다.

struct TLKeyPhotoSection: View {
    let aspect: CGFloat
    private struct Source: Identifiable { let id = UUID(); let image: UIImage }
    @State private var item: PhotosPickerItem?
    @State private var cropping: Source?
    @State private var photo = KeyPhoto.image
    @State private var dim = KeyPhoto.dim
    @State private var textHex = KeyPhoto.textHex
    @State private var problem: String?

    /// 다시 자를 수 있게 고른 사진을 앱에 둔다
    private static var original: URL? {
        let fm = FileManager.default
        guard let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("kb-photo-original.jpg")
    }

    var body: some View {
        Section {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFit()
                    .overlay(Color.black.opacity(dim))
                    .overlay(TLKeyOutline().stroke(.white.opacity(0.7), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel("키캡 사진 미리보기")
            }
            PhotosPicker(selection: $item, matching: .images) {
                Label(photo == nil ? "사진 고르기" : "다른 사진 고르기", systemImage: "photo")
            }
            .onChange(of: item) { _, picked in
                guard let picked else { return }
                Task {
                    let data = try? await picked.loadTransferable(type: Data.self)
                    item = nil
                    guard let data, let image = Self.shrink(data) else { problem = "이 사진은 못 읽었어요."; return }
                    problem = nil
                    cropping = Source(image: image)
                }
            }
            .fullScreenCover(item: $cropping) { source in
                TLKeyPhotoCrop(image: source.image, aspect: aspect) { cropped in
                    cropping = nil
                    if let cropped { use(cropped, from: source.image) }
                }
            }
            if photo != nil {
                Button { recrop() } label: { Label("다시 자르기", systemImage: "crop") }
                VStack(alignment: .leading) {
                    HStack {
                        Text("어둡게")
                        Spacer()
                        Text("\(Int((dim * 100).rounded()))%").foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: Binding(get: { dim }, set: {
                        dim = $0
                        LanguagePreferences.defaults?.set($0, forKey: KeyPhoto.dimKey)
                        KeyboardLive.bump()
                    }), in: 0...KeyPhoto.maxDim, step: 0.05)
                }
                Button(role: .destructive) { remove() } label: { Label("사진 지우기", systemImage: "trash") }
            }
            ColorPicker("키 글자 색", selection: Binding(get: { textColor }, set: { setText(KeyPhoto.hex(UIColor($0))) }), supportsOpacity: false)
            if textHex != nil { Button("글자 색 기본으로") { setText(nil) } }
            if let problem { Text(problem).font(.tl(size: 13)).foregroundStyle(.red) }
        } header: {
            Text("키캡 사진")
        } footer: {
            Text("사진은 키캡에만 깔리고 바탕은 그대로예요. 글자 색을 안 고르면 사진이 있을 땐 흰색이에요.")
        }
    }

    private var textColor: Color {
        if let textHex { return Color(KeyTheme.color(textHex)) }
        return photo != nil ? .white : Color(KeyTheme.current.map { KeyTheme.color($0.text) } ?? .label)
    }

    private func setText(_ hex: UInt32?) {
        textHex = hex
        KeyPhoto.textHex = hex
        KeyboardLive.bump()
    }

    private func use(_ cropped: UIImage, from source: UIImage) {
        guard KeyPhoto.save(cropped) else { problem = "사진을 키보드로 못 넘겼어요. 앱 그룹이 안 잡힌 것 같아요."; return }
        if let url = Self.original { try? source.jpegData(compressionQuality: 0.9)?.write(to: url, options: .atomic) }
        problem = nil
        photo = cropped
        KeyboardLive.bump()
        Haptics.light()
    }

    private func recrop() {
        guard let image = Self.original.flatMap({ try? Data(contentsOf: $0) }).flatMap(UIImage.init(data:)) ?? photo else { return }
        cropping = Source(image: image)
    }

    private func remove() {
        KeyPhoto.save(nil)
        if let url = Self.original { try? FileManager.default.removeItem(at: url) }
        photo = nil
        setText(nil) // 사진에 맞춘 밝은 글자가 흰 키에 남으면 안 보인다
    }

    /// 큰 사진도 긴 변 2400 까지만 (방향도 바로잡힌다)
    private static func shrink(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// 자판의 키 자리 (자르는 틀과 미리보기에 겹쳐 그린다)
private struct TLKeyOutline: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        // 한 칸 = 1/10 폭. 줄마다 (앞 빈칸, 키 폭들)
        let rows: [(CGFloat, [CGFloat])] = [(0, Array(repeating: 1, count: 10)), (0.5, Array(repeating: 1, count: 9)),
                                            (0, [1.3, -0.2] + Array(repeating: 1, count: 7) + [-0.2, 1.3]), (0, [1.25, 1.25, 4.5, 1, 2])]
        let unit = rect.width / 10, gap = unit * 0.15, height = rect.height / 4.28, pitch = (rect.height - height) / 3
        for (row, (start, keys)) in rows.enumerated() {
            var x = start
            for key in keys {
                if key > 0 {
                    path.addRoundedRect(in: CGRect(x: rect.minX + x * unit + gap / 2, y: rect.minY + CGFloat(row) * pitch, width: key * unit - gap, height: height),
                                        cornerSize: CGSize(width: 5, height: 5))
                }
                x += abs(key)
            }
        }
        return path
    }
}

/// 사진 자르기: 틀 안에서 끌고 벌려 맞춘다
struct TLKeyPhotoCrop: View {
    let image: UIImage, aspect: CGFloat
    let done: (UIImage?) -> Void
    @State private var box = TLCropBox()

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let width = max(geo.size.width - 24, 1), size = CGSize(width: width, height: width / aspect)
                VStack(spacing: 18) {
                    TLCropScroll(image: image, size: size, box: box)
                        .frame(width: size.width, height: size.height)
                        .overlay(TLKeyOutline().stroke(.white.opacity(0.85), lineWidth: 1).allowsHitTesting(false))
                        .overlay(Rectangle().stroke(.white, lineWidth: 1).allowsHitTesting(false))
                    Text("끌어서 옮기고, 두 손가락으로 벌려서 키워요.\n하얀 선이 키캡 자리예요.")
                        .font(.tl(size: 14)).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("사진 자르기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { done(nil) } }
                ToolbarItem(placement: .confirmationAction) { Button("적용") { done(box.crop(image)) } }
            }
        }
        .preferredColorScheme(.dark)
    }
}

final class TLCropBox {
    weak var scroll: UIScrollView?

    /// 틀에 보이는 부분만, 폭 1206 까지
    @MainActor func crop(_ image: UIImage) -> UIImage? {
        guard let scroll, scroll.zoomScale > 0, scroll.bounds.width > 0 else { return nil }
        let z = scroll.zoomScale
        let part = CGRect(x: scroll.contentOffset.x / z, y: scroll.contentOffset.y / z, width: scroll.bounds.width / z, height: scroll.bounds.height / z)
        let width = min(1206, max(part.width, 400)), s = width / part.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: (part.height * s).rounded()), format: format).image { _ in
            image.draw(in: CGRect(x: -part.minX * s, y: -part.minY * s, width: image.size.width * s, height: image.size.height * s))
        }
    }
}

struct TLCropScroll: UIViewRepresentable {
    let image: UIImage, size: CGSize, box: TLCropBox

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let view = UIImageView()
        var size = CGSize.zero
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { view }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.bouncesZoom = true
        context.coordinator.view.image = image
        context.coordinator.view.frame = CGRect(origin: .zero, size: image.size)
        scroll.addSubview(context.coordinator.view)
        scroll.contentSize = image.size
        box.scroll = scroll
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        guard context.coordinator.size != size, image.size.width > 0, image.size.height > 0 else { return }
        context.coordinator.size = size
        scroll.frame.size = size
        // 가장 작게 해도 틀이 꽉 찬다
        let fill = max(size.width / image.size.width, size.height / image.size.height)
        scroll.minimumZoomScale = fill
        scroll.maximumZoomScale = fill * 6
        scroll.zoomScale = fill
        scroll.contentOffset = CGPoint(x: max(image.size.width * fill - size.width, 0) / 2, y: max(image.size.height * fill - size.height, 0) / 2)
    }
}
