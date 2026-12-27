package com.bedside.remote

/**
 * Phone-local, intentionally not saveable. An ACK is only for one command and one edit revision.
 */
internal data class PlateDraft(
    val text: String = "",
    private val revision: Long = 0,
    private val submittedId: String? = null,
    private val submittedRevision: Long = -1,
) {
    val valid
        get() = text.isNotEmpty() && text.length <= 4096

    fun edit(value: String) =
        if (value == text) this else copy(text = value, revision = revision + 1)

    fun submitted(id: String?) =
        if (id == null) this else copy(submittedId = id, submittedRevision = revision)

    fun accepted(id: String?): PlateDraft =
        when {
            id == null || id != submittedId -> this
            revision != submittedRevision -> copy(submittedId = null, submittedRevision = -1)
            else -> PlateDraft()
        }
}
