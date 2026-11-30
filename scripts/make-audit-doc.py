#!/usr/bin/env python3
"""Writes the audit document: the benchmark document (Tools/HashmarkBench) of about the given
size, with the words AUDITSTART, AUDITMIDDLE and AUDITEND at its start, middle and end.
    scripts/make-audit-doc.py out.md [bytes, default 10000000]"""
import sys

def document(target, variant=10001):
    out = [f"---\ntitle: Benchmark {variant}\n---\n# Benchmark document {variant}\n\n"]
    size, i, diagrams = len(out[0]), 0, 0
    max_diagrams = 1 if target <= 20_000 else (5 if target <= 2_000_000 else 10)
    while size < target:
        i += 1
        b = f"## Section {i}\n\n"
        b += (f"Paragraph {i}.{variant} with **bold**, _italic_, `inline code`, a [link](https://example.com/{i}) and :rocket:. "
              f"Inline math $x_{{{i}}} = \\frac{{{i + variant}}}{{{i + 1}}}$ sits in the text. "
              + "More ordinary prose to make the section a realistic length. " * 3 + "\n\n")
        b += f"- [ ] task {i}.{variant}\n- [x] done {i}\n- plain item with `code`\n\n"
        if i % 3 == 0:
            lang = ["swift", "javascript", "python", "rust", "json"][i % 5]
            b += f"```{lang}\n" + "".join(f"let value{l}_{i} = compute({l}, {variant}) // comment {l}\n" for l in range(12)) + "```\n\n"
        if i % 4 == 0:
            b += f"| Name | Value | Notes |\n| --- | ---: | :--- |\n| a{i} | {i * variant} | x |\n| b{i} | {i + variant} | y |\n\n"
        if i % 6 == 0:
            b += f"$$\n\\int_0^{{{i}}} x^{{{variant + 1}}}\\,dx = \\frac{{{i}^{{{variant + 2}}}}}{{{variant + 2}}}\n$$\n\n"
        if i % 8 == 0:
            b += f"> [!NOTE]\n> Section {i} note.\n\n"
        if diagrams < max_diagrams and (i % 7 == 0 or target <= 20_000):
            diagrams += 1
            b += f"```mermaid\ngraph LR\n  A{i}[Write {variant}] --> B{i}{{Review}}\n  B{i} -->|ok| C{i}[Ship]\n  B{i} -->|no| A{i}\n```\n\n"
        out.append(b)
        size += len(b.encode())
    return out

target = int(sys.argv[2]) if len(sys.argv) > 2 else 10_000_000
blocks = document(target)
middle = len(blocks) // 2
blocks.insert(middle, "AUDITMIDDLE marks the middle of this document.\n\n")
text = "AUDITSTART is the first word of this document.\n\n" + "".join(blocks) + "\n\nAUDITEND is the last paragraph of this document.\n"
open(sys.argv[1], "w").write(text)
