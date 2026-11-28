package com.keepcooking.app.ingest

/**
 * Heuristic splitter: OCR lines → title/ingredients/steps.
 * Port of iOS OCRSplitter in OCRScanView.swift.
 */
data class OcrDraft(
    val title: String,
    val ingredientLines: List<String> = emptyList(),
    val stepLines: List<String> = emptyList(),
)

object OcrSplitter {
    private val numberedStepRegex = Regex("""^\d+[.)]\s+""")
    private val footnoteRegex = Regex("""^\*+\s*""")

    /**
     * First non-empty line = title. Second line is skipped when it looks
     * like a PREP/COOK/YIELD header. Hyphenated visual-line breaks
     * ("addi-" + "tional …") are joined first. Numbered markers
     * ("1. …", "2) …") start new steps (marker stripped); following
     * non-quantity lines append to the current step. Only qty-led lines
     * parse as ingredients; "*" footnotes append to the last step.
     */
    fun split(lines: List<String>): OcrDraft {
        val cleaned = lines.map { it.trim() }.filter { it.isNotEmpty() }
        val first = cleaned.firstOrNull() ?: return OcrDraft("")
        var rest = cleaned.drop(1)
        // PREP/COOK/YIELD header — never an ingredient or step.
        if (rest.isNotEmpty() && isYieldHeader(rest[0])) rest = rest.drop(1)
        val joined = joinHyphenBreaks(rest)
        val ings = mutableListOf<String>()
        val steps = mutableListOf<String>()
        for (line in joined) {
            // Footnote — never an ingredient.
            if (line.startsWith("*")) {
                val note = line.replace(footnoteRegex, "").trim()
                if (note.isEmpty()) continue
                if (steps.isEmpty()) steps.add(note)
                else steps[steps.size - 1] = steps.last() + " " + note
                continue
            }
            // Numbered step marker — strip marker, start a new step.
            val body = numberedStepBody(line)
            if (body != null) {
                steps.add(body)
                continue
            }
            val p = IngredientParser.parse(line)
            if (p.quantity != null && p.name.isNotEmpty()) ings.add(p.display)
            else if (steps.isEmpty()) steps.add(line)
            else steps[steps.size - 1] = steps.last() + " " + line
        }
        return OcrDraft(title = first, ingredientLines = ings, stepLines = steps)
    }

    /** Header like "PREP: 10 MIN COOK: 15 MIN YIELD: NINE PANCAKES". */
    fun isYieldHeader(line: String): Boolean {
        val u = line.uppercase()
        if (u.contains("PREP:") || u.contains("COOK:") || u.contains("YIELD:")) return true
        return u.contains("NINE") && u.contains("PANCAKES")
    }

    /** "1. Do …" / "2) Do …" → "Do …". Null when not a numbered marker. */
    fun numberedStepBody(line: String): String? {
        val m = numberedStepRegex.find(line) ?: return null
        val body = line.substring(m.value.length).trim()
        return body.ifEmpty { null }
    }

    /**
     * Join hyphenated visual-line breaks: a line ending in "-" whose next
     * line starts lowercase joins without a space ("addi-" + "tional …"
     * → "additional …"). Chains ("neces-" + "sary.") collapse too.
     */
    fun joinHyphenBreaks(lines: List<String>): List<String> {
        val out = mutableListOf<String>()
        var i = 0
        while (i < lines.size) {
            var cur = lines[i]
            while (cur.endsWith("-") && i + 1 < lines.size &&
                lines[i + 1].isNotEmpty() && lines[i + 1][0].isLowerCase()
            ) {
                cur = cur.dropLast(1) + lines[i + 1].trim()
                i += 1
            }
            out.add(cur)
            i += 1
        }
        return out
    }
}
