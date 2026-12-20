allprojects {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://maven.mappls.com/repository/mappls/") }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

val localProps = java.util.Properties().apply {
    val lp = rootProject.file("local.properties")
    if (lp.exists()) lp.reader(Charsets.UTF_8).use { load(it) }
}
val sdkDirPath: String? = localProps.getProperty("sdk.dir")
val installedNdkVersion: String? = sdkDirPath?.let { path ->
    file("$path/ndk")
        .listFiles()
        ?.filter { it.isDirectory }
        ?.map { it.name }
        ?.sorted()
        ?.lastOrNull()
}
val installedPlatforms: Set<String> = sdkDirPath?.let { path ->
    file("$path/platforms")
        .listFiles()
        ?.filter { it.isDirectory }
        ?.map { it.name }
        ?.toSet()
} ?: emptySet()
val fallbackPlatformName: String? = installedPlatforms.sorted().lastOrNull()

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    afterEvaluate {
        val androidExt = extensions.findByName("android") as? com.android.build.gradle.BaseExtension
        if (androidExt != null) {
            val reqNdk = androidExt.ndkVersion
            val hasReqNdk = reqNdk != null &&
                sdkDirPath != null &&
                file("$sdkDirPath/ndk/$reqNdk").isDirectory
            if (!hasReqNdk && installedNdkVersion != null) {
                androidExt.ndkVersion = installedNdkVersion
            }

            val reqCompile = androidExt.compileSdkVersion
            val hasReqPlatform = reqCompile != null &&
                sdkDirPath != null &&
                file("$sdkDirPath/platforms/$reqCompile").isDirectory
            if (!hasReqPlatform && fallbackPlatformName != null) {
                androidExt.compileSdkVersion(fallbackPlatformName)
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
