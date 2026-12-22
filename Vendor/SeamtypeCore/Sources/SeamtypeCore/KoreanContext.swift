import Foundation

/// translate-kemo: 앞뒤 말로 본 한국어 단어의 그럴듯함 (오타 후보 고르기).
/// Data/korean_context.bin: 자막·대화 글에서 센 "앞 단어 → 뒤 단어" 수 (tools/build_korean_context.py).
/// 앞 단어 전체, 끝 두 글자, 끝 한 글자 순으로 본다: 처음 보는 조합이면 더 넓은 쪽으로 물러선다 (Witten–Bell).
/// 파일은 펼쳐 읽지 않고 필요한 데만 본다 (메모리 매핑): 키보드 메모리를 거의 안 쓴다.
public struct KoreanContext: Sendable {
    public static let shared = KoreanContext()
    /// 문장 (또는 문장부호 뒤) 의 처음과 끝
    public static let start = "^"

    private let data: Data
    private let count: Int
    private let total: Double, vocabularyTotal: Double

    init() {
        let file = Resources.koreanContext.flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) } ?? Data()
        guard file.count > 24, file.count % 8 == 0, file.prefix(8) == Data("KCTX0001".utf8) else {
            (data, count, total, vocabularyTotal) = (Data(), 0, 0, 0)
            return
        }
        data = file
        count = file.count / 8 - 3
        (total, vocabularyTotal) = file.withUnsafeBytes {
            (Double($0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)), Double($0.loadUnaligned(fromByteOffset: 16, as: UInt64.self)))
        }
    }

    public var isAvailable: Bool { count > 0 }

    /// `text` 끝에 이어질 말의 앞 단어: 문장부호·영어·자모 뒤면 문장 처음으로 본다
    public static func lastWord(of text: String) -> String {
        let word = String(text.reversed().drop { $0 == " " }.prefix { ("가"..."힣").contains($0) }.reversed())
        return word.isEmpty ? start : word
    }

    /// `word` 가 `before` 뒤에, 그리고 `after` 앞에 올 그럴듯함 (로그). 클수록 좋다.
    public func score(_ word: String, before: String, after: String? = nil, model: KoreanModel) -> Double {
        let p = log(probability(word, after: before, model))
        guard let after else { return p }
        return p + 0.7 * log(probability(after, after: word, model))
    }

    private func probability(_ word: String, after context: String, _ model: KoreanModel) -> Double {
        var p = (value("u" + word) + 0.3 * Double(model.vocabularyCount(word)) + 0.3) / (total + 0.3 * vocabularyTotal + 3e5)
        for order in [1, 2, 9] where order != 2 || context.count >= 2 {
            let end = String(context.suffix(order))
            let n = value("\(order)n" + end)
            guard n > 0 else { continue }
            let k = 4 * value("\(order)d" + end) + 1
            p = (value("\(order)p" + end + "\t" + word) + k * p) / (n + k)
        }
        return p
    }

    /// 한 칸 8바이트, 순서대로: 위 48비트는 이름의 해시, 아래 16비트는 수의 log2 × 2048
    private func value(_ key: String) -> Double {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        h ^= h >> 32
        h = (h &* 0x9e37_79b9_7f4a_7c15) & ~0xFFFF
        return data.withUnsafeBytes { bytes in
            func at(_ i: Int) -> UInt64 { UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: 24 + i * 8, as: UInt64.self)) }
            var low = 0, high = count
            while low < high {
                let mid = (low + high) / 2
                if at(mid) < h { low = mid + 1 } else { high = mid }
            }
            guard low < count, at(low) & ~0xFFFF == h else { return 0 }
            return exp2(Double(at(low) & 0xFFFF) / 2048)
        }
    }
}
