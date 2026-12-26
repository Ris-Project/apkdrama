// Repositori resmi bawaan (andal untuk CI); cermin Aliyun opsional via
// `-Pmirror=aliyun` untuk jaringan China — lihat settings.gradle.kts.
val mirrorAliyun = gradle.startParameter.projectProperties["mirror"] == "aliyun"

allprojects {
    repositories {
        if (mirrorAliyun) {
            maven("https://maven.aliyun.com/repository/google")
            maven("https://maven.aliyun.com/repository/central")
            maven("https://maven.aliyun.com/repository/public")
        }
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
