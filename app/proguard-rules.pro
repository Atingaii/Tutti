# 保留 kotlinx.serialization 生成的序列化器（覆盖 :kettu-kit 与 :app 全部模块）
-keepattributes *Annotation*, InnerClasses, Signature
-dontnote kotlinx.serialization.AnnotationsKt
-keepclassmembers class kotlinx.serialization.json.** {
    *** Companion;
}
-keepclasseswithmembers class kotlinx.serialization.json.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class sh.kettu.**$$serializer { *; }
-keepclassmembers class sh.kettu.** {
    *** Companion;
}
-keepclasseswithmembers class sh.kettu.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep class * implements kotlinx.serialization.KSerializer { *; }

# 显式保留账号与自建中继持久化/协议模型，避免 R8 升级引发序列化或枚举反射兼容问题
-keep class sh.kettu.kit.account.AccountStore$Stored { *; }
-keep class sh.kettu.kit.account.SignedInAccount { *; }
-keep class sh.kettu.kit.account.AccountProfile { *; }
-keep class sh.kettu.kit.account.AccountPlan { *; }
-keep class sh.kettu.kit.account.AccountUsage { *; }
-keep class sh.kettu.kit.remote.HostRelay { *; }
-keep class sh.kettu.kit.remote.KnownHost { *; }
-keep class sh.kettu.kit.model.HostSettings$Remote { *; }
-keep class sh.kettu.kit.model.HostSettings$RelayChoice { *; }
-keep class sh.kettu.kit.model.HostSettings$OwnRelaySettings { *; }
-keepclassmembers enum sh.kettu.kit.** {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# BouncyCastle 仅在 Noise.kt 中直接静态引用 Ed25519/X25519 轻量原语，交由 R8 按可达性自动裁剪其余未使用包（约省 4+ MB）
-dontwarn org.bouncycastle.**

# 保留 WebView JavascriptInterface（含匿名桥接类）
-keepattributes JavascriptInterface
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# JNI resolves the native WebRTC callbacks by their original names.
-keep class org.webrtc.** { *; }
-dontwarn org.webrtc.**
