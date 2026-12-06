/* Written by hand for TextMate’s rave build; CMake’s generate_export_header()
   writes it upstream. Library and extensions are linked statically into the
   cmark-gfm executable (CMake’s CMARK_GFM_STATIC_DEFINE case), so the export
   macros are empty. */
#ifndef CMARK_GFM_EXPORT_H
#define CMARK_GFM_EXPORT_H

#define CMARK_GFM_EXPORT
#define CMARK_GFM_NO_EXPORT

#endif
