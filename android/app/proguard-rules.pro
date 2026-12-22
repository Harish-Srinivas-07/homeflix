# Homeflix release R8 keep rules
# media_kit_video and mobile_scanner already ship consumerProguardFiles.

# Keep Flutter native/engine entrypoints and our FileProvider
-keep class com.harish.homeflix.** { *; }
-keep class sk.fourq.otaupdate.OtaUpdateFileProvider { *; }
-keep class com.alexmercerind.media_kit.** { *; }
-keep class com.alexmercerind.media_kit_video.** { *; }

# Keep flutter_secure_storage Tink / Crypto classes if accessed reflectively
-keep class com.it_nomads.fluttersecurestorage.** { *; }

# Suppress harmless missing-class warnings for optional Play Core / split-install refs
-dontwarn com.google.android.play.core.**

# libtorrent4j is called from native code by name
-keep class org.libtorrent4j.swig.** { *; }
