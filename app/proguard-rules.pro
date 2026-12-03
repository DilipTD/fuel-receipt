# Smaller and faster release build. Names are kept (no obfuscation) so crash traces stay readable.
-dontobfuscate
-keepattributes SourceFile,LineNumberTable,*Annotation*,Signature,InnerClasses,EnclosingMethod

# Home-screen cards are created by class name (Widgets.kt)
-keep class * extends com.dilip.carobd.CardWidget { <init>(); }

# Anything the app reads by name from preferences or backups
-keepclassmembers enum com.dilip.carobd.** { *; }

# Libraries ship their own rules; just silence optional references
-dontwarn androidx.car.app.**
-dontwarn com.google.android.gms.**
