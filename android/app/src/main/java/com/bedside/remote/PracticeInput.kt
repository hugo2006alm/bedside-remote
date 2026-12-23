package com.bedside.remote

/** Bound local practice text without splitting an emoji's UTF-16 surrogate pair on paste. */
internal fun practiceText(value: String): String {
    if (value.length <= 120) return value
    val limit = if (value[119].isHighSurrogate() && value[120].isLowSurrogate()) 119 else 120
    return value.substring(0, limit)
}

internal fun practicePosition(previous: Float, delta: Float, span: Float): Float =
    if (!span.isFinite() || !delta.isFinite() || span <= 0f) previous
    else (previous + delta / span).coerceIn(0f, 1f)
