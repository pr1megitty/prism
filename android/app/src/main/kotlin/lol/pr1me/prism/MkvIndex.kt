package lol.pr1me.prism

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorsFactory
import androidx.media3.extractor.ForwardingExtractorInput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.mkv.MatroskaExtractor
import androidx.media3.extractor.text.DefaultSubtitleParserFactory
import androidx.media3.extractor.text.SubtitleParser
import java.io.EOFException

private const val SEGMENT = 0x18538067
private const val SEEK_HEAD = 0x114D9B74
private const val SEEK = 0x4DBB
private const val SEEK_ID = 0x53AB
private const val SEEK_POSITION = 0x53AC
private const val CUES = 0x1C53BB6B

/** ExoPlayer's own file readers, with [MkvExtractor] for MKV. */
@UnstableApi
class PrismExtractors : ExtractorsFactory {
    private val standard = DefaultExtractorsFactory()
    private var subtitles: SubtitleParser.Factory = DefaultSubtitleParserFactory()

    override fun setSubtitleParserFactory(factory: SubtitleParser.Factory): ExtractorsFactory {
        subtitles = factory
        standard.setSubtitleParserFactory(factory)
        return this
    }

    override fun createExtractors(): Array<Extractor> = createExtractors(Uri.EMPTY, emptyMap())

    override fun createExtractors(uri: Uri, headers: Map<String, List<String>>): Array<Extractor> =
        standard.createExtractors(uri, headers)
            .map { if (it.javaClass == MatroskaExtractor::class.java) MkvExtractor(MkvReader(subtitles)) else it }
            .toTypedArray()
}

/**
 * Some MKV files list only a second table of contents at the start, and that one (at the end of the
 * file) says where the seek index is. ExoPlayer does not follow it and plays such a file as one it
 * can't seek in: every seek, and resuming, went back to 0:00.
 *
 * [MkvReader] gives ExoPlayer the second table's place as if it were the index. ExoPlayer jumps
 * there before the first picture, and this class reads the real place and sends it on.
 */
@UnstableApi
class MkvExtractor(private val mkv: MkvReader) : Extractor by mkv {
    private var atTable = false
    private var back = 0L // where the video starts, in case there is no index after all

    override fun read(input: ExtractorInput, seekPosition: PositionHolder): Int {
        if (atTable) {
            atTable = false
            seekPosition.position = inside(input, indexFrom(input)) ?: noIndex()
            return Extractor.RESULT_SEEK
        }
        val result = mkv.read(input, seekPosition)
        if (result == Extractor.RESULT_SEEK && seekPosition.position == mkv.table) {
            back = input.position
            if (inside(input, mkv.table) != null) atTable = true else seekPosition.position = noIndex()
        }
        return result
    }

    override fun seek(position: Long, timeUs: Long) {
        atTable = false
        mkv.seek(position, timeUs)
    }

    /** A file cut short points past its end; asking the server for that would stop playback. */
    private fun inside(input: ExtractorInput, place: Long?): Long? =
        place?.takeIf { input.length == C.LENGTH_UNSET.toLong() || it < input.length }

    private fun noIndex(): Long {
        mkv.noIndex()
        return back
    }

    /** The index's place in the file, from the table of contents [input] stands at. */
    private fun indexFrom(input: ExtractorInput): Long? {
        try {
            val head = ByteArray(5)
            input.readFully(head, 0, 5)
            if (Ebml(head).id() != SEEK_HEAD) return null
            val more = Integer.numberOfLeadingZeros(head[4].toInt() and 0xFF) - 24
            if (more > 7) return null
            val size = head.copyOfRange(4, 5 + more)
            input.readFully(size, 1, more)
            val length = Ebml(size).size()
            if (length > 65536) return null
            val body = ByteArray(length.toInt())
            input.readFully(body, 0, body.size)
            return indexIn(body)?.let { it + mkv.segment }
        } catch (_: EOFException) {
            return null
        }
    }
}

/** The index's place written in a table of contents, counted from the start of the segment. */
internal fun indexIn(table: ByteArray): Long? {
    try {
        val t = Ebml(table)
        while (t.at < table.size) {
            val entry = t.id()
            val end = t.size().toInt() + t.at
            var what = 0L
            var place: Long? = null
            while (entry == SEEK && t.at < end) {
                val field = t.id()
                val value = t.number(t.size().toInt())
                if (field == SEEK_ID) what = value
                if (field == SEEK_POSITION) place = value
            }
            if (what == CUES.toLong() && place != null) return place
            t.at = end
        }
    } catch (_: IndexOutOfBoundsException) { // damaged
    }
    return null
}

/** Reads the numbers MKV is made of. */
private class Ebml(private val b: ByteArray) {
    var at = 0

    fun number(bytes: Int): Long {
        var v = 0L
        repeat(bytes) { v = (v shl 8) or (b[at++].toLong() and 0xFF) }
        return v
    }

    private fun width() = Integer.numberOfLeadingZeros(b[at].toInt() and 0xFF) - 23

    fun id(): Int = number(width()).toInt()

    fun size(): Long {
        val w = width()
        return number(w) and ((1L shl (7 * w)) - 1)
    }
}

@UnstableApi
class MkvReader(subtitles: SubtitleParser.Factory) : MatroskaExtractor(subtitles) {
    var segment = 0L
        private set

    /** Where the second table of contents is, when the first one does not list the index. */
    var table: Long = C.INDEX_UNSET.toLong()
        private set
    private var tableEntry = false
    private var indexListed = false

    override fun startMasterElement(id: Int, contentPosition: Long, contentSize: Long) {
        if (id == SEGMENT) segment = contentPosition
        if (id == SEEK) tableEntry = false
        super.startMasterElement(id, contentPosition, contentSize)
    }

    override fun binaryElement(id: Int, contentSize: Int, input: ExtractorInput) {
        if (id != SEEK_ID) return super.binaryElement(id, contentSize, input)
        super.binaryElement(id, contentSize, object : ForwardingExtractorInput(input) {
            override fun readFully(target: ByteArray, offset: Int, length: Int) {
                super.readFully(target, offset, length)
                if (length != 4) return
                when (Ebml(target.copyOfRange(offset, offset + 4)).id()) {
                    CUES -> {
                        indexListed = true
                        table = C.INDEX_UNSET.toLong()
                    }
                    SEEK_HEAD -> if (!indexListed) {
                        tableEntry = true
                        for (i in 0..3) target[offset + i] = (CUES ushr (24 - 8 * i)).toByte()
                    }
                }
            }
        })
    }

    override fun integerElement(id: Int, value: Long) {
        if (id == SEEK_POSITION && tableEntry) table = value + segment
        super.integerElement(id, value)
    }

    /** What ExoPlayer does for a file without an index: it plays, but can't seek. */
    fun noIndex() {
        super.startMasterElement(CUES, 0, 0)
        super.endMasterElement(CUES)
    }
}
