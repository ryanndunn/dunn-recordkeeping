# Release builds shrink code with R8. Keep what is loaded by reflection.

# WorkManager (used by native_geofence) builds its Room database by reflection.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.work.** { *; }
