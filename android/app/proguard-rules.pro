# App-specific R8 / ProGuard rules for the release build.
#
# The Flutter Gradle plugin already supplies Android's optimize defaults and
# Flutter's own keep rules, and each plugin ships the rules it needs. Add a
# rule here only when a release build or a release-only crash shows that R8
# removed or renamed something that is reached by name (reflection / JNI).

# Compile-time-only annotations referenced by some libraries (for example
# Tink, pulled in by flutter_secure_storage). They are not present at runtime;
# without these lines R8 can stop the build with "Missing classes".
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn org.checkerframework.**

# Keep file names and line numbers so crash reports stay readable once Play
# Console applies the mapping file that is bundled in the .aab.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
