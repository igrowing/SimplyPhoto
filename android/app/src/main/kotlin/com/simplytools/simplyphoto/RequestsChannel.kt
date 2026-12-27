package com.simplytools.simplyphoto

import android.app.Activity
import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.system.Os
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/** An album file is far smaller. */
private const val MAX_TEXT = 1024 * 1024

/** The document providers of Android itself, whose addresses tell where a file is. */
private const val STORAGE_DOCUMENTS = "com.android.externalstorage.documents"
private const val MEDIA_DOCUMENTS = "com.android.providers.media.documents"

private val FOLDER_TYPES = setOf(DocumentsContract.Document.MIME_TYPE_DIR, "resource/folder", "inode/directory")

/** Name and root folder of each storage volume. */
fun storageRoots(context: Context): Map<String, String> = context.getExternalFilesDirs(null).filterNotNull().withIndex()
    .associate { (index, folder) ->
        val root = folder.path.substringBefore("/Android/data/")
        (if (index == 0) "primary" else root.substringAfterLast('/')) to root
    }

/**
 * Takes what other apps ask for (25.1), and answers them. Describes a request for Dart, which checks it and decides.
 *
 * The app itself passes [isApp], a screen that only chooses photos for another app does not.
 */
class RequestsChannel(private val activity: Activity, messenger: BinaryMessenger, private val isApp: Boolean) {
    private val main = Handler(Looper.getMainLooper())

    /** Other apps answer slowly, or not at all. */
    private val worker = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "simplyphoto/requests").apply { setMethodCallHandler(::onCall) }

    /** The request the app was started with, until Dart asks for it. */
    private var first: Intent? = null
    private var isReady = false

    init {
        if (isApp) app = this
    }

    /** The screen was started with [intent], or gets another one now. */
    fun receive(intent: Intent) {
        if (!isReady) {
            first = intent
            return
        }
        worker.execute {
            val request = runCatching { describe(intent) }.getOrNull() ?: mapOf("action" to "unknown")
            main.post { channel.invokeMethod("request", request) }
        }
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        fun answer(work: () -> Any?) = runCatching(work).fold(
            { result.success(if (it is Unit) null else it) },
            { result.error(it.javaClass.simpleName, "The request failed", (it as? TooManyPhotos)?.possible) },
        )
        when (call.method) {
            "first" -> {
                val intent = first
                first = null
                isReady = true
                if (intent == null) return result.success(null)
                worker.execute {
                    val request = runCatching { describe(intent) }.getOrNull() ?: mapOf("action" to "unknown")
                    main.post { result.success(request) }
                }
            }
            "readText" -> {
                val uri = Uri.parse(call.arguments as String)
                worker.execute {
                    val text = runCatching { readText(uri) }
                    main.post {
                        text.fold({ result.success(it) }, { result.error(it.javaClass.simpleName, "Not readable", null) })
                    }
                }
            }
            "answerPhotos" -> answer { answerPhotos(call.argument<List<String>>("uris")!!.map(Uri::parse)) }
            "answerLink" -> answer { finish(Intent().setData(Uri.parse(call.arguments as String))) }
            "cancel" -> answer { finish(null) }
            "leave" -> answer { activity.moveTaskToBack(true) }
            "updateApp" -> updateApp(result)
            else -> result.notImplemented()
        }
    }

    private fun finish(answer: Intent?) {
        if (answer == null) activity.setResult(Activity.RESULT_CANCELED) else activity.setResult(Activity.RESULT_OK, answer)
        activity.finish()
    }

    /** The other app may read exactly these photos, as long as its screen is open (EXT-4). */
    private fun answerPhotos(uris: List<Uri>) {
        val answer = Intent().setData(uris.first()).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        answer.clipData = ClipData.newRawUri(null, uris.first())
            .apply { for (uri in uris.drop(1)) addItem(ClipData.Item(uri)) }
        checkSize(answer, uris.size)
        finish(answer)
    }

    /** Lets the app itself bring the library up to date, if it runs. Two that write it would get in each other's way. */
    private fun updateApp(result: MethodChannel.Result) {
        val other = app
        if (isApp || other == null || !other.isReady) return result.success(false)
        other.channel.invokeMethod("update", null, object : MethodChannel.Result {
            override fun success(answer: Any?) = result.success(true)
            override fun error(code: String, message: String?, details: Any?) = result.success(false)
            override fun notImplemented() = result.success(false)
        })
    }

    private fun describe(intent: Intent): Map<String, Any?> {
        val action = when (intent.action) {
            Intent.ACTION_MAIN, null -> return mapOf("action" to "open")
            Intent.ACTION_EDIT -> "edit"
            Intent.ACTION_PICK, Intent.ACTION_GET_CONTENT -> "pick"
            else -> "view"
        }
        @Suppress("DEPRECATION") // The new form needs Android 13 and has errors there.
        val uri = intent.data ?: intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM) ?: intent.clipData?.getItemAt(0)?.uri
        if (action == "pick") {
            val types = intent.getStringArrayExtra(Intent.EXTRA_MIME_TYPES)?.toList()
                ?: listOfNotNull(intent.resolveType(activity))
            return mapOf(
                "action" to action, "link" to uri?.toString(), "types" to types,
                "multiple" to intent.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false),
            )
        }
        return mapOf("action" to action, "link" to uri?.toString(), "file" to uri?.let { describeFile(it, intent.type) })
    }

    /** Null if [uri] is no file. */
    private fun describeFile(uri: Uri, givenType: String?): Map<String, Any?>? {
        val resolver = activity.contentResolver
        val roots = storageRoots(activity)
        val plain = when (uri.scheme) {
            // Also written without a scheme.
            ContentResolver.SCHEME_FILE, null -> File(uri.path ?: return null).canonicalFile
            ContentResolver.SCHEME_CONTENT -> null
            else -> return null
        }
        var name = plain?.name ?: ""
        var size = plain?.length()
        if (plain == null) {
            query(uri, OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE) {
                name = it.getString(0) ?: ""
                size = if (it.isNull(1)) null else it.getLong(1)
            }
            // Not a mere number of the other app.
            if (name.isEmpty()) name = uri.lastPathSegment?.substringAfterLast('/')?.takeIf { '.' in it } ?: ""
        }
        val file = plain ?: runCatching { fileOf(uri) }.getOrNull()
        val (volume, root) = roots.entries.firstOrNull { file != null && "${file.path}/".startsWith("${it.value}/") }
            ?.toPair() ?: (null to null)
        val type = givenType?.takeIf { !it.contains('*') } ?: runCatching { resolver.getType(uri) }.getOrNull()
            ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
        val isFolder = type in FOLDER_TYPES || file?.isDirectory == true
        return mapOf(
            // A plain file outside the shared storage could be one of the app's own.
            "uri" to if (plain != null) Uri.fromFile(plain).toString() else uri.toString(),
            "name" to name,
            "type" to (type ?: givenType),
            "size" to size,
            "volume" to volume,
            "path" to root?.let { file?.path?.removePrefix(it)?.trim('/') },
            "folder" to isFolder,
            "readable" to when {
                isFolder -> true
                plain != null -> volume != null && plain.canRead()
                else -> runCatching { resolver.openFileDescriptor(uri, "r")?.use { true } }.getOrNull() ?: false
            },
        )
    }

    /** Where the file behind a content address is, null if that is not known. */
    private fun fileOf(uri: Uri): File? {
        if (uri.authority == STORAGE_DOCUMENTS) {
            val id = if (DocumentsContract.isDocumentUri(activity, uri)) {
                DocumentsContract.getDocumentId(uri)
            } else {
                DocumentsContract.getTreeDocumentId(uri)
            }
            val root = storageRoots(activity)[id.substringBefore(':')] ?: return null
            return File(root, id.substringAfter(':', "")).canonicalFile
        }
        val media = when (uri.authority) {
            MediaStore.AUTHORITY -> uri
            MEDIA_DOCUMENTS -> {
                val id = DocumentsContract.getDocumentId(uri).substringAfter(':')
                MediaStore.Files.getContentUri("external").buildUpon().appendPath(id).build()
            }
            else -> null
        }
        if (media != null) {
            var path: String? = null
            @Suppress("DEPRECATION") // The only column that gives the path on every version.
            query(media, MediaStore.MediaColumns.DATA) { path = it.getString(0) }
            return path?.let(::File)
        }
        // Many apps hand over a file of the shared storage by an address of their own.
        return activity.contentResolver.openFileDescriptor(uri, "r")?.use { File(Os.readlink("/proc/self/fd/${it.fd}")) }
    }

    /** Other apps may answer with an error or not at all. The rest of the request is still of use then. */
    private fun query(uri: Uri, vararg columns: String, read: (Cursor) -> Unit) {
        runCatching {
            activity.contentResolver.query(uri, columns, null, null, null)?.use { if (it.moveToFirst()) read(it) }
        }
    }

    private fun readText(uri: Uri): String {
        val bytes = activity.contentResolver.openInputStream(uri)?.use { input ->
            val buffer = ByteArray(MAX_TEXT + 1)
            var count = 0
            while (count < buffer.size) {
                val read = input.read(buffer, count, buffer.size - count)
                if (read < 0) break
                count += read
            }
            buffer.copyOf(count)
        } ?: throw IOException("The file is gone")
        if (bytes.size > MAX_TEXT) throw IOException("Too large")
        return bytes.toString(Charsets.UTF_8)
    }

    fun dispose() {
        if (app === this) app = null
        worker.shutdown()
    }

    private companion object {
        /** The channel of the app itself, while it runs. */
        var app: RequestsChannel? = null
    }
}
