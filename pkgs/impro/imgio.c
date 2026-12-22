/****************************************************************************
 *
 * NAME
 *   imgio.c
 *
 * DESCRIPTION
 *   PNG and Targa, to and from bytes in memory, using the stb libraries in
 *   external/ (public domain).
 *
 *   Pixels start at the top left, channels are R G B A (or gray, or gray and
 *   alpha), one byte each: 16 bit files are reduced to 8, and palettes and
 *   packed grays expanded.
 *
 ****************************************************************************/

#include <stdlib.h>
#include <string.h>

#include "img.h"

/* static: stim2 and other packages in the process have their own copies */
#define STB_IMAGE_IMPLEMENTATION
#define STB_IMAGE_STATIC
#define STBI_ONLY_PNG
#define STBI_ONLY_TGA
#define STBI_NO_STDIO
#include "external/stb_image.h"

#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STB_IMAGE_WRITE_STATIC
#define STBI_WRITE_NO_STDIO
#include "external/stb_image_write.h"

int img_decodeInfo(const byte *bytes, size_t n, int *w, int *h, int *d)
{
  if (n > 0x7fffffff) return 0;
  return stbi_info_from_memory(bytes, (int) n, w, h, d);
}

/* returns pixels to be freed, or NULL */
byte *img_decode(const byte *bytes, size_t n, int *w, int *h, int *d)
{
  int found;
  /* ask for the depth that img_decodeInfo reports, so that they agree */
  if (!img_decodeInfo(bytes, n, w, h, d)) return NULL;
  return stbi_load_from_memory(bytes, (int) n, w, h, &found, *d);
}

typedef struct {
  byte *bytes;
  size_t n, room;
  int failed;
} BUFFER;

static void append(void *context, void *data, int size)
{
  BUFFER *b = (BUFFER *) context;
  if (b->failed) return;
  if (b->n + size > b->room) {
    size_t room = 2*(b->n + size);
    byte *more = (byte *) realloc(b->bytes, room);
    if (!more) { b->failed = 1; return; }
    b->bytes = more;
    b->room = room;
  }
  memcpy(b->bytes + b->n, data, size);
  b->n += size;
}

/* returns the bytes of a file, to be freed, or NULL */
byte *img_encode(int format, const byte *pixels, int w, int h, int d,
		 size_t *n)
{
  BUFFER b = { NULL, 0, 0, 0 };
  int ok;

  if (d < 1 || d > 4 || w < 1 || h < 1) return NULL;
  if (format == IMG_PNG)
    ok = stbi_write_png_to_func(append, &b, w, h, d, pixels, w*d);
  else				/* its header has 16 bits for each side */
    ok = w < 65536 && h < 65536 &&
      stbi_write_tga_to_func(append, &b, w, h, d, pixels);
  if (!ok || b.failed) {
    free(b.bytes);
    return NULL;
  }
  *n = b.n;
  return b.bytes;
}
