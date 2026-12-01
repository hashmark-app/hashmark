import Foundation

/// VoiceOver on iOS doesn't read MathML in a web view (a formula is an empty element), so the
/// reader gives each formula spoken text: KaTeX's MathML turned into words ("h sub max minus
/// h sub min"), in text that's hidden on screen but read in place, in the flow of the sentence.
/// The drawn formula is hidden from VoiceOver. Runs in the reader's own content world (page
/// JavaScript stays off).
enum MathSpeech {
    static let css = """
    .mdr-math-speech { position: absolute; width: 1px; height: 1px; margin: -1px; padding: 0; border: 0;
      overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; }
    """

    static let script = #"""
    (() => {
      const words = { "−": "minus", "-": "minus", "+": "plus", "=": "equals", "×": "times", "·": "times",
        "÷": "divided by", "±": "plus or minus", "<": "less than", ">": "greater than", "≤": "less than or equal to",
        "≥": "greater than or equal to", "≠": "not equal to", "≈": "approximately equal to", "→": "to",
        "∞": "infinity", "∑": "the sum of", "∏": "the product of", "∫": "the integral of", "(": "open paren",
        ")": "close paren", "[": "open bracket", "]": "close bracket", "{": "open brace", "}": "close brace",
        "|": "vertical bar", "′": "prime", "π": "pi", "θ": "theta", "α": "alpha", "β": "beta", "γ": "gamma",
        "δ": "delta", "λ": "lambda", "μ": "mu", "σ": "sigma", "ω": "omega", "Δ": "delta", "Σ": "sigma" };
      const text = (n) => { const t = (n.textContent || "").trim(); return words[t] || t; };
      const kids = (n) => Array.from(n.children);
      function row(nodes) {
        // Adjacent single letters are one name ("max"), as they're usually read.
        const parts = [];
        let letters = "";
        for (const n of nodes) {
          const t = (n.textContent || "").trim();
          if (n.localName === "mi" && /^[A-Za-z]$/.test(t)) { letters += t; continue; }
          if (letters) { parts.push(letters); letters = ""; }
          const s = say(n);
          if (s) parts.push(s);
        }
        if (letters) parts.push(letters);
        return parts.join(" ");
      }
      function say(n) {
        const c = kids(n);
        switch (n.localName) {
          case "mi": case "mn": case "mtext": case "mo": case "ms": return text(n);
          case "mspace": return "";
          case "msub": return say(c[0]) + " sub " + say(c[1]);
          case "msup": {
            const sup = (c[1].textContent || "").trim();
            if (sup === "2") return say(c[0]) + " squared";
            if (sup === "3") return say(c[0]) + " cubed";
            if (sup === "′") return say(c[0]) + " prime";
            return say(c[0]) + " to the power " + say(c[1]);
          }
          case "msubsup": return say(c[0]) + " sub " + say(c[1]) + " to the power " + say(c[2]);
          case "mfrac": return "the fraction " + say(c[0]) + " over " + say(c[1]) + ", end fraction";
          case "msqrt": return "the square root of " + row(c) + ", end root";
          case "mroot": return "the root " + say(c[1]) + " of " + say(c[0]) + ", end root";
          case "munder": return say(c[0]) + " under " + say(c[1]);
          case "mover": return say(c[0]) + " over " + say(c[1]);
          case "munderover": return say(c[0]) + " from " + say(c[1]) + " to " + say(c[2]);
          case "annotation": case "annotation-xml": return "";
          default: return row(c);
        }
      }
      for (const math of document.querySelectorAll(".katex math")) {
        const katex = math.closest(".katex");
        if (!katex || katex.dataset.mdrSpoken) continue;
        katex.dataset.mdrSpoken = "1";
        const speech = document.createElement("span");
        speech.className = "mdr-math-speech";
        speech.textContent = say(math).replace(/\s+/g, " ").trim();
        katex.setAttribute("aria-hidden", "true");
        katex.parentNode.insertBefore(speech, katex);
      }
    })();
    """#
}
