package io.doitlocal.do_it

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class BackupJob : JobService() {
    private var active: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val engine = DoItEngine.get(this)
        active = params
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .invokeMethod("exportIfDue", null, object : MethodChannel.Result {
                override fun success(result: Any?) = complete(false)
                override fun error(code: String, message: String?, details: Any?) = complete(true)
                override fun notImplemented() = complete(true)

                private fun complete(retry: Boolean) {
                    if (active !== params) return
                    active = null
                    jobFinished(params, retry)
                }
            })
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        active = null
        return true
    }

    companion object {
        private const val CHANNEL = "doit/backup"
        private const val JOB_ID = 2401
        private val writer = Executors.newSingleThreadExecutor()

        internal fun register(context: Context, messenger: BinaryMessenger) {
            val main = Handler(Looper.getMainLooper())
            MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedule" -> {
                        val jobs = context.getSystemService(JobScheduler::class.java)
                        if (call.arguments == true) {
                            if (jobs.getPendingJob(JOB_ID) == null) {
                                val job = JobInfo.Builder(JOB_ID, ComponentName(context, BackupJob::class.java))
                                    .setPeriodic(TimeUnit.DAYS.toMillis(1))
                                    .setPersisted(true)
                                    .build()
                                if (jobs.schedule(job) != JobScheduler.RESULT_SUCCESS) {
                                    result.error("backup", "无法安排自动备份", null)
                                    return@setMethodCallHandler
                                }
                            }
                        } else {
                            jobs.cancel(JOB_ID)
                        }
                        result.success(null)
                    }
                    "write" -> {
                        val tree = Uri.parse(call.argument<String>("path")!!)
                        val name = call.argument<String>("name")!!
                        val bytes = call.argument<ByteArray>("bytes")!!
                        writer.execute {
                            try {
                                write(context, tree, name, bytes)
                                main.post { result.success(null) }
                            } catch (error: Exception) {
                                main.post { result.error("backup", error.message, null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }

        private fun write(context: Context, tree: Uri, name: String, bytes: ByteArray) {
            val resolver = context.contentResolver
            val folder = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
            val file = DocumentsContract.createDocument(resolver, folder, "application/json", name)
                ?: error("无法创建备份文件")
            try {
                val output = resolver.openOutputStream(file, "w") ?: error("无法打开备份文件")
                output.use { it.write(bytes) }
            } catch (error: Exception) {
                runCatching { DocumentsContract.deleteDocument(resolver, file) }
                throw error
            }
        }
    }
}
