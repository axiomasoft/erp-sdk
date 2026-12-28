/* Check the actual amalgamation, including SHA-verified vendor builds. */
#include <sqlite3mc_amalgamation.c>

#if SQLITE3MC_VERSION_MAJOR != 2 || SQLITE3MC_VERSION_MINOR != 8 || SQLITE3MC_VERSION_RELEASE != 0 || SQLITE3MC_VERSION_SUBRELEASE != 0
#error "Expected SQLite3MC 2.8.0"
#endif

/* Upstream defines the KDF constant unconditionally inside the amalgamation. */
#if CODEC_TYPE != CODEC_TYPE_CHACHA20 || CHACHA20_LEGACY_DEFAULT != 0 || CHACHA20_KDF_ITER_DEFAULT != 64007
#error "Expected non-legacy ChaCha20 with 64007 KDF iterations"
#endif
