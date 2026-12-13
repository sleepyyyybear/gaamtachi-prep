---
sessionId: session-261213-185502-10x2
---

# Requirements

### Goal
Explain how to configure the regenerated keystore password for this build using local Gradle settings, including creating the user-level Gradle properties file if it does not exist, without changing project source files or the keystore.

### Scope
- Identify the Gradle property names consumed by the existing Android signing configuration.
- Show where to set them locally and how to retry the build.
- Keep credentials out of tracked project files.

# Technical Design

### Current Implementation
`flutter/android/app/build.gradle.kts` reads `debugStorePassword` and `debugKeyPassword` from Gradle properties for the `debug` signing config, defaulting both to `android`. The `release` build type also uses this debug signing config. The project-level `flutter/android/gradle.properties` does not currently define either password.

### Configuration Guidance
If `~/.gradle/gradle.properties` does not exist, create the `~/.gradle` directory and the file. Add `debugStorePassword` and `debugKeyPassword` there; use the same value for both if the keystore uses one password for the store and key. Save the file and rerun the build; do not put credentials in the repository.

# Delivery Steps

### Step 1: Point out the local Gradle properties
The user knows which local file and property names control the build's debug signing passwords.

- Direct the user to `~/.gradle/gradle.properties`, rather than the tracked `flutter/android/gradle.properties`.
- If the user-level file is missing, explain how to create the `~/.gradle` directory and then create the properties file.
- Show the `debugStorePassword` and `debugKeyPassword` entries and clarify that they may be the same.

### Step 2: Retry signing with the configured values
The build uses the locally configured passwords without any source or keystore changes.

- Explain that `flutter/android/app/build.gradle.kts` already reads these Gradle properties.
- Have the user save the local properties file and rerun their build.
- Remind the user not to commit the local credentials.