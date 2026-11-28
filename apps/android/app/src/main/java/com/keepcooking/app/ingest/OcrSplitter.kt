package com.keepcooking.app.ingest

/**
 * Heuristic splitter: OCR lines → title/ingredients/steps.
 * Port of iOS OCRSplitter in OCRScanView.swift.
 */
data class OcrDraft(
    val title: String,
    val ingredientLines: List<String> = emptyList(),
    val stepLines: List<String> = emptyList(),
    val prepMinutes: Int? = null,
    val cookMinutes: Int? = null,
    /** Joined "*" footnote text. Mobile review UI has no separate description
     * field, so footnotes also stay appended to the last step (API/web carry
     * them in `description` instead) — this field is for consumers/tests. */
    val footnote: String = "",
)

object OcrSplitter {
    private val numberedStepRegex = Regex("""^\d+[.)](\s+|$)""")
    private val footnoteRegex = Regex("""^\*+\s*""")
    private val metaHeaderRegex = Regex("""^\s*(MAKES?|SERVES?|SERVINGS?|YIELD)\b""", RegexOption.IGNORE_CASE)

    /**
     * First non-empty line = title. PREP/COOK/YIELD (or MAKES/SERVES) headers
     * are skipped at any position (times captured into the draft).
     * Hyphenated visual-line breaks ("addi-" + "tional …") are joined first
     * ("all-" + "purpose" keeps its hyphen). Numbered markers ("1. …",
     * "2) …") start new steps (marker stripped; a bare "1." line is
     * dropped). Only qty-led lines parse as ingredients; "*" footnotes are
     * collected and appended to the last step.
     *
     * Step continuation: an unnumbered non-qty line appends to the previous
     * step only when (a) that step came from a numbered marker in this parse,
     * or (b) the line looks like a wrapped fragment (starts lowercase, or
     * the previous step lacks terminal punctuation). Otherwise each
     * unnumbered line starts a NEW step — so pasted free text ("Heat
     * oven…", "Whisk…") stays as separate steps while numbered OCR
     * fragments still group.
     */
    fun split(lines: List<String>): OcrDraft {
        val cleaned = lines.map { it.trim() }.filter { it.isNotEmpty() }
        val first = cleaned.firstOrNull() ?: return OcrDraft("")
        val rest = cleaned.drop(1)
        val joined = joinHyphenBreaks(rest)
        val ings = mutableListOf<String>()
        val steps = mutableListOf<String>()
        val footnotes = mutableListOf<String>()
        var prepMinutes: Int? = null
        var cookMinutes: Int? = null
        var lastStepWasNumbered = false
        for (line in joined) {
            // Meta header at any position — never an ingredient or step.
            if (isYieldHeader(line)) {
                if (prepMinutes == null) minutesAfter("PREP", line)?.let { prepMinutes = it }
                if (cookMinutes == null) minutesAfter("COOK", line)?.let { cookMinutes = it }
                continue
            }
            // Footnote — never an ingredient.
            if (line.startsWith("*")) {
                val note = line.replace(footnoteRegex, "").trim()
                if (note.isEmpty()) continue
                footnotes.add(note)
                if (steps.isEmpty()) steps.add(note)
                else steps[steps.size - 1] = steps.last() + " " + note
                continue
            }
            // Numbered step marker — strip marker, start a new step.
            // A bare "1." marker carries no text and is dropped.
            val body = numberedStepBody(line)
            if (body != null) {
                if (body.isEmpty()) continue
                steps.add(body)
                lastStepWasNumbered = true
                continue
            }
            val p = IngredientParser.parse(line)
            if (p.quantity != null && p.name.isNotEmpty()) {
                ings.add(p.display)
                continue
            }
            if (steps.isEmpty()) {
                steps.add(line)
                lastStepWasNumbered = false
            } else if (lastStepWasNumbered || isWrappedFragment(line, steps.last())) {
                // Fragment of the current step (ML Kit returns one entry per
                // visual line) — append, don't start a new step.
                steps[steps.size - 1] = steps.last() + " " + line
            } else {
                steps.add(line)
                lastStepWasNumbered = false
            }
        }
        return OcrDraft(
            title = first,
            ingredientLines = ings,
            stepLines = steps,
            prepMinutes = prepMinutes,
            cookMinutes = cookMinutes,
            footnote = footnotes.joinToString(" "),
        )
    }

    /** Generic header: PREP:/COOK:/YIELD: anywhere, or a leading
     * MAKES/SERVES/SERVINGS/YIELD header ("Makes 4 servings", "Serves 4"),
     * plus the legacy NINE+PANCAKES OCR header. */
    fun isYieldHeader(line: String): Boolean {
        val u = line.uppercase()
        if (u.contains("PREP:") || u.contains("COOK:") || u.contains("YIELD:")) return true
        if (metaHeaderRegex.containsMatchIn(line)) return true
        return u.contains("NINE") && u.contains("PANCAKES")
    }

    /** "PREP: 10 MIN" → 10. Clamped to 0...10080 like the API lane. */
    fun minutesAfter(label: String, line: String): Int? {
        val m = Regex(label + """\s*:?\s*(\d+)""", RegexOption.IGNORE_CASE).find(line) ?: return null
        return m.groupValues[1].toIntOrNull()?.coerceIn(0, 10080)
    }

    /** Soft-wrapped OCR fragment: starts lowercase, or the previous step has
     * no terminal punctuation yet (mid-sentence visual-line break). */
    fun isWrappedFragment(line: String, previousStep: String): Boolean {
        val first = line.firstOrNull()
        if (first != null && first.isLowerCase()) return true
        val prev = previousStep.trimEnd()
        if (prev.isEmpty()) return false
        val last = prev.last()
        return last != '.' && last != '!' && last != '?'
    }

    /** "1. Do …" / "2) Do …" → "Do …". A bare "1." marker returns "" (the
     * caller drops it). Null when not a numbered marker ("1.5 cups" is a qty). */
    fun numberedStepBody(line: String): String? {
        val m = numberedStepRegex.find(line) ?: return null
        return line.substring(m.value.length).trim()
    }

    /**
     * Join hyphenated visual-line breaks: a line ending in "-" whose next
     * line starts lowercase joins ("addi-" + "tional …" → "additional …").
     * Known compound prefixes ("all-", "self-", "non-", …) keep the hyphen
     * ("all-" + "purpose" → "all-purpose"). Chains ("neces-" + "sary.")
     * collapse too. Uppercase next line = real hyphen, kept separate.
     */
    fun joinHyphenBreaks(lines: List<String>): List<String> {
        val out = mutableListOf<String>()
        var i = 0
        while (i < lines.size) {
            var cur = lines[i]
            while (cur.endsWith("-") && i + 1 < lines.size &&
                lines[i + 1].isNotEmpty() && lines[i + 1][0].isLowerCase()
            ) {
                val next = lines[i + 1].trim()
                cur = if (compoundHyphenJoin(cur)) cur + next else cur.dropLast(1) + next
                i += 1
            }
            out.add(cur)
            i += 1
        }
        return out
    }

    /** True when the fragment before a trailing "-" is a known compound
     * prefix whose hyphen must survive the join ("all-", "self-", "well-",
     * "whole-", "semi-", "non-", "pre-", "re-"). */
    fun compoundHyphenJoin(line: String): Boolean {
        val stem = if (line.endsWith("-")) line.dropLast(1) else line
        val run = stem.reversed().takeWhile { it.isLetter() }.reversed().joinToString("").lowercase()
        return run in setOf("all", "self", "whole", "well", "semi", "non", "pre", "re")
    }
}
