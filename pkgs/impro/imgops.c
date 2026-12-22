/****************************************************************************
 *
 * NAME
 *   imgops.c
 *
 * DESCRIPTION
 *   Polygons, region fills, and changes of size and direction.
 *
 *   None of these change the source image: each returns a new one, or NULL if
 *   there is no memory for it.  Nothing here keeps state between calls, so
 *   threads can work on different images at once.
 *
 ****************************************************************************/

#include <stdlib.h>
#include <string.h>
#include <math.h>

#include "img.h"

typedef long long wide;

/*************************************************************************/
/*                               Polygons                                */
/*************************************************************************/

/*
 * A polygon is first drawn into a mask with a byte for each pixel.  An edge
 * pixel is either in or out, so the image gets the given color or keeps its
 * own: masks made this way hold no in-between values.
 */
enum { OUTSIDE = 0, INSIDE = 1, OUTLINE = 2 };

/* far beyond any image, and small enough for the products below */
#define FAR_AWAY (1 << 24)

static int to_pixel(float v)
{
  double r = floor((double) v + 0.5);
  if (!(r > -FAR_AWAY)) return -FAR_AWAY; /* also for NaN */
  if (r > FAR_AWAY) return FAR_AWAY;
  return (int) r;
}

static int compare_ints(const void *a, const void *b)
{
  int x = *(const int *) a, y = *(const int *) b;
  return (x > y) - (x < y);
}

static void mask_span(byte *mask, int w, int y, int x0, int x1, int value)
{
  if (x0 < 0) x0 = 0;
  if (x1 > w-1) x1 = w-1;
  if (x0 <= x1) memset(mask + (size_t) y*w + x0, value, x1-x0+1);
}

/* a line one pixel wide, both ends included */
static void mask_line(byte *mask, int w, int h,
		      int x0, int y0, int x1, int y1, int value)
{
  /* step along the longer direction, a, and round the other one, b */
  int across = abs(x1-x0) > abs(y1-y0);
  int a0 = across ? x0 : y0, b0 = across ? y0 : x0;
  int a1 = across ? x1 : y1, b1 = across ? y1 : x1;
  int na = across ? w : h, nb = across ? h : w;
  int a, first, last;
  wide b, n, db, num;

  if (a0 > a1) {		/* the same pixels in either direction */
    int t;
    t = a0; a0 = a1; a1 = t;
    t = b0; b0 = b1; b1 = t;
  }
  n = a1-a0;
  db = b1-b0;
  first = a0 < 0 ? 0 : a0;
  last = a1 > na-1 ? na-1 : a1;
  for (a = first; a <= last; a++) {
    b = b0;
    if (n) {			/* round(db*(a-a0)/n), halves going up */
      num = 2*db*(a-a0) + n;
      b += num >= 0 ? num/(2*n) : -((2*n-1-num)/(2*n));
    }
    if (b < 0 || b >= nb) continue;
    if (across) mask[(size_t) b*w + a] = value;
    else mask[(size_t) a*w + b] = value;
  }
}

/*
 * Fill between the 1st and 2nd edge that a line of pixels crosses, the 3rd
 * and 4th, and so on (the even-odd rule), including the pixels on the edges.
 * Where two edges meet, the line counts them once if the outline passes
 * through it, and twice if the outline turns back.
 */
static int mask_inside(byte *mask, int w, int h, int np, int *px, int *py)
{
  typedef struct { int x0, y0, dx, len, step, last; } EDGE;
  EDGE *edges = (EDGE *) malloc((size_t) np * sizeof(EDGE));
  size_t *start = (size_t *) calloc((size_t) h+1, sizeof(size_t));
  int *cross = NULL;
  int i, j, y, n = 0, ok = 0;
  size_t k;

  if (!edges || !start) goto done;

  for (i = 0; i < np; i++) {
    j = (i+1) % np;
    if (py[i] == py[j]) continue; /* its ends belong to other edges */
    edges[n].x0 = px[i];
    edges[n].y0 = py[i];
    edges[n].dx = px[j]-px[i];
    edges[n].len = abs(py[j]-py[i]);
    edges[n].step = py[j] > py[i] ? 1 : -1;
    n++;
  }

  if (!n) {			/* flat */
    int x0 = px[0], x1 = px[0];
    for (i = 1; i < np; i++) {
      if (px[i] < x0) x0 = px[i];
      if (px[i] > x1) x1 = px[i];
    }
    if (py[0] >= 0 && py[0] < h) mask_span(mask, w, py[0], x0, x1, INSIDE);
    ok = 1;
    goto done;
  }

  /* start[y] .. start[y+1] will be the crossings of line y */
#define EACH_ROW_OF(e)							\
  for (i = (e)->step > 0 ? -(e)->y0 : (e)->y0-(h-1), i = i < 0 ? 0 : i;	\
       i <= (e)->last && (y = (e)->y0 + (e)->step*i, y >= 0 && y < h); i++)

  for (j = 0; j < n; j++) {
    EDGE *e = &edges[j];
    e->last = e->len - (edges[(j+1) % n].step == e->step);
    EACH_ROW_OF(e) start[y+1]++;
  }
  for (y = 0; y < h; y++) start[y+1] += start[y];
  if (!(cross = (int *) malloc((start[h]+1) * sizeof(int)))) goto done;
  for (j = 0; j < n; j++) {
    EDGE *e = &edges[j];
    int half = e->dx > 0 ? e->len/2 : -(e->len/2);
    EACH_ROW_OF(e)
      cross[start[y]++] = e->x0 + (int) (((wide) i*e->dx + half)/e->len);
  }
#undef EACH_ROW_OF

  /* each start[y] has moved on to where the next line starts */
  for (y = 0, k = 0; y < h; k = start[y++]) {
    size_t c, end = start[y];
    if (end-k > 1) qsort(cross+k, end-k, sizeof(int), compare_ints);
    for (c = k; c+1 < end; c += 2)
      mask_span(mask, w, y, cross[c], cross[c+1], INSIDE);
  }
  ok = 1;

 done:
  free(edges);
  free(start);
  free(cross);
  return ok;
}

/*
 * Color the pixels of a polygon given by where, but only in the channels
 * whose bit is set (1=R 2=G 4=B 8=A).  The corners are rounded to pixels.
 *
 *   IMG_POLY_FILL      the inside, with the edges
 *   IMG_POLY_SOLID     the same and the outline, which reaches up to a pixel
 *                      further along slanted edges
 *   IMG_POLY_LINE      the outline
 *   IMG_POLY_AROUND    everything but the inside, with the outline
 */
IMG_IMAGE *img_polygon(IMG_IMAGE *img, int np, float *x, float *y,
		       byte *color, int channels, int where, char *name)
{
  int w = img->width, h = img->height, d = img->depth;
  IMG_IMAGE *result = img_copy(img, name);
  byte *mask = (byte *) calloc(img->size ? (size_t) w*h : 1, 1);
  int *px = (int *) malloc(2 * (size_t) (np > 0 ? np : 1) * sizeof(int));
  int *py = px + (np > 0 ? np : 0);
  int i, c, ok = 0;
  int paint[3];
  size_t k, npix = (size_t) w*h;
  byte *p;

  if (!result || !mask || !px) goto done;
  ok = 1;
  if (np < 1 || !img->size) goto done;

  for (i = 0; i < np; i++) {
    px[i] = to_pixel(x[i]);
    py[i] = to_pixel(y[i]);
  }

  /* a point or a line has no inside, so all of these draw just that */
  if (np > 2 && where != IMG_POLY_LINE)
    if (!(ok = mask_inside(mask, w, h, np, px, py))) goto done;
  if (np < 3 || where != IMG_POLY_FILL)
    for (i = 0; i < np; i++)
      mask_line(mask, w, h, px[i], py[i], px[(i+1) % np], py[(i+1) % np],
		OUTLINE);

  paint[OUTSIDE] = where == IMG_POLY_AROUND;
  paint[INSIDE]  = where != IMG_POLY_AROUND;
  paint[OUTLINE] = 1;
  for (k = 0, p = result->data; k < npix; k++, p += d) {
    if (!paint[mask[k]]) continue;
    if (d == 4 && channels == 15) memcpy(p, color, 4); /* faster */
    else for (c = 0; c < d; c++)
      if (channels & (1 << c)) p[c] = color[c];
  }

 done:
  free(mask);
  free(px);
  if (!ok && result) {
    freeimage(result);
    result = NULL;
  }
  return result;
}


/*************************************************************************/
/*                             Region Fills                              */
/*************************************************************************/

/*
 * Mark in seen the pixels of one color that connect to pixel at, sideways or
 * up and down.  todo has room for every pixel.
 */
static void mark_region(IMG_IMAGE *img, size_t at, byte *seen, size_t *todo)
{
  size_t w = img->width, d = img->depth, npix = w*img->height, n = 0;
  byte *data = img->data, *color = data + at*d;

#define VISIT(q)							\
  if (!seen[q] && !memcmp(data + (q)*d, color, d)) { seen[q] = 1; todo[n++] = q; }

  VISIT(at);
  while (n) {
    size_t k = todo[--n], x = k % w;
    if (x > 0) VISIT(k-1);
    if (x < w-1) VISIT(k+1);
    if (k >= w) VISIT(k-w);
    if (k+w < npix) VISIT(k+w);
  }
#undef VISIT
}

/* color the region of one color that x,y is in */
IMG_IMAGE *img_fillRegion(IMG_IMAGE *img, int x, int y, byte *color,
			  char *name)
{
  size_t npix = (size_t) img->width*img->height, k;
  IMG_IMAGE *result = img_copy(img, name);
  byte *seen = (byte *) calloc(npix+1, 1);
  size_t *todo = (size_t *) malloc((npix+1) * sizeof(size_t));

  if (!result || !seen || !todo) {
    if (result) freeimage(result);
    result = NULL;
  }
  else if (x >= 0 && y >= 0 && x < (int) img->width && y < (int) img->height) {
    mark_region(img, (size_t) y*img->width + x, seen, todo);
    for (k = 0; k < npix; k++)
      if (seen[k]) memcpy(result->data + k*img->depth, color, img->depth);
  }
  free(seen);
  free(todo);
  return result;
}

/* how many separate white regions there are; -1 without memory */
int img_countWhiteRegions(IMG_IMAGE *img)
{
  size_t npix = (size_t) img->width*img->height, k;
  int d = img->depth, colors = d > 2 ? 3 : 1, n = 0;
  byte *seen = (byte *) calloc(npix+1, 1);
  size_t *todo = (size_t *) malloc((npix+1) * sizeof(size_t));

  if (!seen || !todo) n = -1;
  else {
    for (k = 0; k < npix; k++) {
      if (seen[k] || memcmp(img->data + k*d, "\377\377\377", colors)) continue;
      mark_region(img, k, seen, todo);
      n++;
    }
  }
  free(seen);
  free(todo);
  return n;
}


/*************************************************************************/
/*                          Size and Direction                           */
/*************************************************************************/

/* the value at a position between pixels; outside of the image it is 0 */
static byte between(IMG_IMAGE *img, double x, double y, int c)
{
  int w = img->width, h = img->height, d = img->depth;
  double fx = floor(x), fy = floor(y), sum = 0.0;
  int i, j;

  if (!(fx >= -1 && fy >= -1 && fx < w && fy < h)) return 0;
  for (j = 0; j < 2; j++) {
    for (i = 0; i < 2; i++) {
      int u = (int) fx + i, v = (int) fy + j;
      if (u < 0 || v < 0 || u >= w || v >= h) continue;
      sum += img->data[((size_t) v*w + u)*d + c] *
	(i ? x-fx : 1-(x-fx)) * (j ? y-fy : 1-(y-fy));
    }
  }
  return (byte) (sum + 0.5);
}

/*
 * Make n values into m, step apart in both: when shrinking, the mean of the
 * part each new one covers, and otherwise in between the nearest two.
 */
static void resample(const float *in, int n, float *out, int m, size_t step)
{
  double scale = (double) n/m;
  int i, j;

  for (j = 0; j < m; j++, out += step) {
    double from = (double) j*n/m, sum = 0;
    i = (int) from;
    if (m < n) {
      double to = (j+1.0)*n/m;
      for (; i < n && i < to; i++) {
	double a = i > from ? i : from, b = i+1 < to ? i+1 : to;
	sum += (b-a)*in[i*step];
      }
      *out = (float) (sum/scale);
    }
    else {			/* the last one goes on to the border */
      int next = i < n-1 ? i+1 : i;
      *out = (float) (in[i*step] + (from-i)*(in[next*step]-in[i*step]));
    }
  }
}

IMG_IMAGE *img_resize(IMG_IMAGE *img, int width, int height, int linear,
		      char *name)
{
  int w = img->width, h = img->height, d = img->depth, x, y, c;
  IMG_IMAGE *result = initimage(width, height, d, name);
  float *in = NULL, *wide_done = NULL, *out = NULL;
  size_t i, row = (size_t) width*d;
  byte *p;

  if (!result) return NULL;
  p = result->data;
  if (!linear) {
    for (y = 0; y < height; y++)
      for (x = 0; x < width; x++, p += d)
	memcpy(p, img->data + (((wide) y*h/height)*w + (wide) x*w/width)*d, d);
    return result;
  }

  in = (float *) malloc((size_t) w*d * sizeof(float));
  wide_done = (float *) malloc(row*h * sizeof(float));
  out = (float *) malloc(row*height * sizeof(float));
  if (!in || !wide_done || !out) {
    freeimage(result);
    result = NULL;
    goto done;
  }
  for (y = 0; y < h; y++) {
    for (i = 0; i < (size_t) w*d; i++) in[i] = img->data[(size_t) y*w*d + i];
    for (c = 0; c < d; c++)
      resample(in+c, w, wide_done + y*row + c, width, d);
  }
  for (i = 0; i < row; i++) resample(wide_done+i, h, out+i, height, row);
  for (i = 0; i < row*height; i++) p[i] = (byte) (out[i] + 0.5f);

 done:
  free(in);
  free(wide_done);
  free(out);
  return result;
}

/* the part from x0,y0 to x1,y1, both included */
IMG_IMAGE *img_crop(IMG_IMAGE *img, int x0, int y0, int x1, int y1,
		    char *name)
{
  IMG_IMAGE *result;
  size_t row;
  int y;

  if (x0 < 0 || y0 < 0 || x1 < x0 || y1 < y0 ||
      x1 >= (int) img->width || y1 >= (int) img->height) return NULL;
  if (!(result = initimage(x1-x0+1, y1-y0+1, img->depth, name))) return NULL;
  row = (size_t) result->width*img->depth;
  for (y = y0; y <= y1; y++)
    memcpy(result->data + (y-y0)*row,
	   img->data + ((size_t) y*img->width + x0)*img->depth, row);
  return result;
}

/* axis 'x' swaps left and right, 'y' top and bottom */
IMG_IMAGE *img_mirror(IMG_IMAGE *img, char axis, char *name)
{
  int w = img->width, h = img->height, d = img->depth, x, y;
  IMG_IMAGE *result = initimage(w, h, d, name);
  byte *p;

  if (!result) return NULL;
  for (y = 0, p = result->data; y < h; y++)
    for (x = 0; x < w; x++, p += d)
      memcpy(p, img->data + ((size_t) (axis == 'y' ? h-1-y : y)*w +
			     (axis == 'x' ? w-1-x : x))*d, d);
  return result;
}

/*
 * Turn clockwise by an angle in degrees.  The new image is as large as the
 * turned one needs, and 0 in the corners this adds.
 */
IMG_IMAGE *img_rotate(IMG_IMAGE *img, double angle, int linear, char *name)
{
  int w = img->width, h = img->height, d = img->depth;
  double turn = fmod(angle, 360.0), ca, sa, cx, cy, nx, ny;
  int width, height, x, y, c;
  IMG_IMAGE *result;
  byte *p;

  if (turn < 0) turn += 360.0;
  ca = cos(turn*3.14159265358979323846/180.0);
  sa = sin(turn*3.14159265358979323846/180.0);
  if (fmod(turn, 90.0) == 0.0) { /* exactly, so that no pixel changes */
    ca = floor(ca+0.5);
    sa = floor(sa+0.5);
    linear = 0;
  }

  width = (int) floor(1.5 + fabs((w-1)*ca) + fabs((h-1)*sa));
  height = (int) floor(1.5 + fabs((w-1)*sa) + fabs((h-1)*ca));
  if (!(result = initimage(width, height, d, name))) return NULL;

  cx = (w-1)/2.0;
  cy = (h-1)/2.0;
  for (y = 0, p = result->data; y < height; y++) {
    ny = y - (height-1)/2.0;
    for (x = 0; x < width; x++, p += d) {
      double u, v;
      nx = x - (width-1)/2.0;
      u = cx + nx*ca + ny*sa;
      v = cy - nx*sa + ny*ca;
      if (linear) {
	for (c = 0; c < d; c++) p[c] = between(img, u, v, c);
      }
      else {
	u = floor(u+0.5);
	v = floor(v+0.5);
	if (u >= 0 && v >= 0 && u < w && v < h)
	  memcpy(p, img->data + ((size_t) v*w + (size_t) u)*d, d);
      }
    }
  }
  return result;
}

/*
 * Gaussian blur, sigma in pixels.  Beyond the border the image goes on with
 * its last pixel, or with 0 if extend is 0.
 */
IMG_IMAGE *img_blur(IMG_IMAGE *img, double sigma, int extend, char *name)
{
  int w = img->width, h = img->height, d = img->depth;
  int longest = w > h ? w : h;
  int radius = sigma < longest ? (int) ceil(3*sigma) : 3*longest;
  IMG_IMAGE *result = img_copy(img, name);
  float *kernel, *half, sum = 0;
  int x, y, c, i;

  if (!result || !(sigma > 0) || !img->size) return result;
  kernel = (float *) malloc((2*(size_t) radius+1) * sizeof(float));
  half = (float *) malloc((size_t) w*h*d * sizeof(float));
  if (!kernel || !half) {
    freeimage(result);
    result = NULL;
    goto done;
  }

  for (i = -radius; i <= radius; i++)
    sum += kernel[i+radius] = (float) exp(-0.5*i*i/(sigma*sigma));
  for (i = 0; i <= 2*radius; i++) kernel[i] /= sum;

  /* sideways into half, then up and down into the result */
#define BLUR_AT(at, n, value)						\
  for (sum = 0, i = -radius; i <= radius; i++) {			\
    int q = (at)+i;							\
    if (q < 0 || q >= (n)) {						\
      if (!extend) continue;						\
      q = q < 0 ? 0 : (n)-1;						\
    }									\
    sum += kernel[i+radius] * (value);					\
  }

  for (y = 0; y < h; y++)
    for (x = 0; x < w; x++)
      for (c = 0; c < d; c++) {
	BLUR_AT(x, w, img->data[((size_t) y*w + q)*d + c]);
	half[((size_t) y*w + x)*d + c] = sum;
      }
  for (y = 0; y < h; y++)
    for (x = 0; x < w; x++)
      for (c = 0; c < d; c++) {
	BLUR_AT(y, h, half[((size_t) q*w + x)*d + c]);
	result->data[((size_t) y*w + x)*d + c] =
	  (byte) (sum > 254.5f ? 255 : sum + 0.5f);
      }
#undef BLUR_AT

 done:
  free(kernel);
  free(half);
  return result;
}
