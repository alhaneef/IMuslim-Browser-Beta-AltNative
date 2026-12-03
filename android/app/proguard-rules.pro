# proguard-rules.pro — IMuslim Browser AltNative.
#
# BismiLLAH Ar-Rahman Ar-Raheem.
#
# alt_jni.c resolves AltQuickJsHost.AltNativeBridge methods BY NAME through
# GetMethodID, and the JNI entry points are bound to the mangled class name
# Java_com_imuslim_alt_engine_AltQuickJsHost_*. R8 must therefore keep both
# classes and their members untouched. Everything else (pure Kotlin view code)
# may shrink freely.

-keep class com.imuslim.alt.engine.AltQuickJsHost { *; }
-keep class com.imuslim.alt.engine.AltQuickJsHost$AltNativeBridge { *; }
-keepclassmembers class com.imuslim.alt.engine.AltQuickJsHost$AltNativeBridge { *; }

-keepattributes Signature,InnerClasses,EnclosingMethod

# Keep honest failure paths intact (org.json reflection-free, so nothing else needed).
