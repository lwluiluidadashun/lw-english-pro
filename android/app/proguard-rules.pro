# Flutter / Android 默认保留规则
-keep class com.yidubu.engpro.** { *; }
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# google_mlkit_text_recognition 的 initialize() 静态引用了 4 个可选语种识别器
# （中文/天城文/日文/韩文），本 App 只用拉丁（bundled），不打这些模型包。
# R8 因此报 Missing class；这些分支运行时不会走到，抑制告警即可。
# 来源：google_ml_kit_flutter issue #744；规则由 R8 missing_rules.txt 生成。
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder

# 2026-12-17 真机 release 崩溃实证：ML Kit 靠反射实例化 ComponentRegistrar，
# firebase-components 的 consumer 规则只有 `-keep class * implements ComponentRegistrar`
# （见 configuration.txt），只保类名、不保无参 <init>() → R8 裁掉构造函数 →
# 冷启动 `NoSuchMethodException: ...TextRegistrar.<init> []` → OCR 整条链不可用。
# 官方实证 issue：techempower-org/candela#1727（2026-09-06，跨设备与 AGP 版本稳定复现）。
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}

# 双语 OCR 真的用 latin + chinese 两套引擎；R8 把 Options$Builder 当未使用类裁掉
# （mapping.txt 里 ChineseTextRecognizerOptions$Builder -> R8$$REMOVED$$CLASS$$379），
# gms 内部混淆类还大量走注册/反射链，一并保留。规则限定在 ML Kit 命名空间，不动全包通配。
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }

# Flutter deferred components / Play Core：本 App 不用动态功能模块，抑制告警
-dontwarn com.google.android.play.core.splitcompat.SplitCompatApplication
-dontwarn com.google.android.play.core.splitinstall.SplitInstallException
-dontwarn com.google.android.play.core.splitinstall.SplitInstallManager
-dontwarn com.google.android.play.core.splitinstall.SplitInstallManagerFactory
-dontwarn com.google.android.play.core.splitinstall.SplitInstallRequest
-dontwarn com.google.android.play.core.splitinstall.SplitInstallRequest$Builder
-dontwarn com.google.android.play.core.splitinstall.SplitInstallSessionState
-dontwarn com.google.android.play.core.splitinstall.SplitInstallStateUpdatedListener
-dontwarn com.google.android.play.core.tasks.OnFailureListener
-dontwarn com.google.android.play.core.tasks.OnSuccessListener
-dontwarn com.google.android.play.core.tasks.Task
