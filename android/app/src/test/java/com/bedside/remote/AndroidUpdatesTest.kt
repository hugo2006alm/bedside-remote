package com.bedside.remote

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AndroidUpdatesTest {
    @Test
    fun onlyOffersNewOfficialReleasesWithAnAndroidPackage() {
        val digest = "sha256:" + "a".repeat(64)
        val validTag = "v0.5.1-alpha.1"
        val valid =
            AndroidUpdates.Candidate(
                validTag,
                false,
                listOf(
                    AndroidUpdates.Asset(
                        "bedside-remote-android-$validTag.apk",
                        "uploaded",
                        digest,
                    ),
                    AndroidUpdates.Asset("SHA256SUMS.txt", "uploaded", digest),
                ),
            )
        val drafts = valid.copy(tag_name = "v0.9.9-alpha.1", draft = true)
        val wrong = valid.copy(tag_name = "v0.6.1")
        val missingDigest = valid.copy(assets = valid.assets.map { it.copy(digest = null) })
        assertEquals(
            "https://github.com/hugo2006alm/bedside-remote/releases/tag/$validTag",
            AndroidUpdates.select(listOf(valid, drafts, wrong), "0.5.0-alpha.1")?.page,
        )
        assertNull(AndroidUpdates.select(listOf(valid), "0.5.1-alpha.1"))
        assertNull(AndroidUpdates.select(listOf(valid), "0.6.0"))
        assertNull(AndroidUpdates.select(listOf(missingDigest), "0.5.0-alpha.1"))
    }
}
