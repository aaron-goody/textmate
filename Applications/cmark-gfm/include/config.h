/* Written by hand for TextMate’s rave build; CMake generates it upstream from
   vendor/src/config.h.in. macOS/clang has <stdbool.h>, __builtin_expect and
   __attribute__, so every #cmakedefine is on and the MSVC fallbacks are gone. */
#ifndef CMARK_CONFIG_H
#define CMARK_CONFIG_H

#ifdef __cplusplus
extern "C" {
#endif

#define HAVE_STDBOOL_H
#include <stdbool.h>

#define HAVE___BUILTIN_EXPECT

#define HAVE___ATTRIBUTE__
#define CMARK_ATTRIBUTE(list) __attribute__ (list)

#ifndef CMARK_INLINE
#define CMARK_INLINE inline
#endif

#ifdef __cplusplus
}
#endif

#endif
