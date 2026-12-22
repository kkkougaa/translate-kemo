"""Vendor/SeamtypeCore/.../Data/korean_context.bin 만들기 (KoreanContext.swift 가 읽는다).

이어진 한국어 단어 짝을 센다. 문장은 싣지 않고 여러 번 나온 짝의 수만 (해시로) 남긴다.
  python3 tools/build_korean_context.py 자막.parquet 대화.parquet ChatbotData.csv ratings.txt
자막: huggingface sentence-transformers/parallel-sentences-opensubtitles en-ko
대화: huggingface Human-Convs/Bluesky-Korean-Multi-Turn-Conversations
ChatbotData.csv: github songys/Chatbot_data, ratings.txt: github e9t/nsmc
필요: pip install pyarrow numpy
KCTX_SKIP=파일: 그 파일의 구절(한 줄에 하나)은 세지 않는다 (채점용 문장 빼기)
"""
import csv, math, os, re, struct, sys
from collections import Counter
import numpy as np, pyarrow.parquet as pq

DATA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../Vendor/SeamtypeCore/Sources/SeamtypeCore/Data/")
MIN_CONTEXT, MIN_PAIR = 8, {1: 5, 2: 5, 9: 4}


def texts(subtitles, talks, chatbot, reviews):
    yield from dict.fromkeys(x for x in pq.read_table(subtitles, columns=["non_english"]).column(0).to_pylist() if x)
    for thread in pq.read_table(talks, columns=["messages"]).column(0).to_pylist():
        for message in dict.fromkeys(m["content"] for m in thread):
            yield from re.sub(r"https?://\S+|[@#]\S+", " . ", message).split("\n")
    yield from dict.fromkeys(s for row in list(csv.reader(open(chatbot)))[1:] for s in row[:2])
    yield from (l.split("\t")[1] for l in open(reviews).read().split("\n")[1:] if l.count("\t") == 2)


def key(name):
    h = 0xCBF29CE484222325
    for b in name.encode():
        h = (h ^ b) * 0x100000001B3 & 0xFFFFFFFFFFFFFFFF
    h ^= h >> 32
    return (h * 0x9E3779B97F4A7C15 & 0xFFFFFFFFFFFFFFFF) & ~0xFFFF


def main():
    skip = set(open(os.environ["KCTX_SKIP"]).read().split("\n")) if "KCTX_SKIP" in os.environ else set()
    pairs, words = Counter(), Counter()
    for text in texts(*sys.argv[1:5]):
        for part in re.split(r"[^가-힣 ]+", text):
            s = part.split()
            if not s or (skip and " ".join(s) in skip):
                continue
            s = ["^", *s, "$"]
            words.update(s)
            pairs.update(zip(s, s[1:]))
    out = {"u" + w: c for w, c in words.items() if c >= 2}
    for order in (1, 2, 9):
        n, d, p = Counter(), Counter(), Counter()
        for (a, b), c in pairs.items():
            p[a[-order:], b] += c
        for (a, _), c in p.items():
            n[a] += c
            d[a] += 1
        for a, c in n.items():
            if c >= MIN_CONTEXT:
                out[f"{order}n{a}"], out[f"{order}d{a}"] = c, d[a]
        out.update((f"{order}p{a}\t{b}", c) for (a, b), c in p.items() if c >= MIN_PAIR[order])
    rows = np.fromiter((key(k) | round(math.log2(c) * 2048) for k, c in out.items()), dtype="<u8", count=len(out))
    rows.sort()
    vocabulary = sum(int(l.split("\t")[1]) for l in open(DATA + "korean_vocabulary.txt") if "\t" in l)
    with open(os.environ.get("KCTX_OUT", DATA + "korean_context.bin"), "wb") as f:
        f.write(b"KCTX0001" + struct.pack("<QQ", sum(words.values()), vocabulary))
        f.write(rows.tobytes())
    print(len(rows), "칸", round(len(rows) * 8 / 1e6, 1), "MB")


main()
