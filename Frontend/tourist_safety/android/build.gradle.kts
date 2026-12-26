// C:\Dev\smart-tourist-safety-app\Frontend\tourist_safety\android\build.gradle.kts
plugins {
    id("com.google.gms.google-services") version "4.6.0" apply false
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

// A half loaded file stays when a retry gets no answer at all. background_downloader (9.7.1, and 9.8.1 as well) deletes it then: after a tunnel
// or airplane mode an offline model of some 600 MB began again from nothing. The one file of it is compiled with those lines put in; when a newer
// version reads differently the build stops here, to see whether this is still needed.
subprojects {
    if (name != "background_downloader") return@subprojects
    val theirs = file("src/main/kotlin/com/bbflight/background_downloader/DownloadTaskRunner.kt")
    val ours = layout.buildDirectory.dir("kept").get().asFile
    val keep = tasks.register("keepHalfLoadedFiles") {
        inputs.file(theirs)
        outputs.dir(ours)
        doLast {
            val text = theirs.readText().replace("\r\n", "\n")
            val old = """        } else {
            // if it cannot be resumed, delete the temp file
            deleteTempFile()
"""
            check(text.split(old).size == 2) { "background_downloader changed: see whether it keeps a half loaded file by itself now (android/build.gradle.kts)" }
            ours.deleteRecursively()
            ours.mkdirs()
            ours.resolve(theirs.name).writeText(
                text.replace(
                    old,
                    """        } else if (hasTempFile && isResume && !serverAcceptsRanges && requiredStartByte > 0L
            && (responseStatusCode == null || responseStatusCode == 408 || responseStatusCode == 429 || responseStatusCode!! >= 500)) {
            // no answer from the server: what is there waits for the next try
            val resumeData = ResumeData(task, tempFilePath, requiredStartByte, eTag)
            if (task.retriesRemaining > 0 && task.logicalParentId() == null) {
                pendingRetryResumeData = resumeData
            } else {
                processResumeData(resumeData, prefs, context.appContext)
            }
$old""",
                ),
            )
        }
    }
    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile>().configureEach {
        dependsOn(keep)
        exclude { it.file == theirs }
        source(ours)
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
