/************************************************************************/
/*                                                                      */
/* randvars.c - random number functions                                 */
/*                                                                      */
/************************************************************************/

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#include <sys/time.h>
#else
#include <time.h>
#include <windows.h>
#endif
#include <sys/types.h>
#include <sys/stat.h>
#include <math.h>
#include "utilc.h"              /* utility functions                    */
#include "lablib.h"

#ifdef QNX
#include <unix.h>
#endif

static float ran1(int *idum);  /* Numerical recipes                    */
static float ran4(int *idum);  /* Numerical recipes                    */
static float gasdev(int *idum);
static void psdes(unsigned int *lword, unsigned int *irword);

/*
 * All generator state is per thread, so a thread that seeds with ranset()
 * draws the same numbers whatever other threads are doing.  A thread that
 * draws without having seeded is auto-seeded on its first draw.
 */
#if defined(_MSC_VER)
#define RAND_TLS __declspec(thread)
#elif defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L && \
  !defined(__STDC_NO_THREADS__)
#define RAND_TLS _Thread_local
#else
#define RAND_TLS __thread
#endif

static RAND_TLS int my_rseed = 0;
static RAND_TLS int rand_seeded = 0;	/* has this thread been seeded? */

/*
 * The generator behind frand() and ran(), except on Windows, which uses
 * ran4.  It is POSIX drand48/lrand48 written out, because libc keeps one
 * drand48 state for the whole process; the sequences are the same.
 */
#if !defined(OS2) && !defined(_WIN32)
static RAND_TLS unsigned long long rand48_state = 0;

static void seed_rand48(int seed)
{
  rand48_state = ((unsigned long long) (unsigned int) seed << 16) | 0x330EULL;
}

static unsigned long long next_rand48(void)
{
  rand48_state = (rand48_state * 0x5DEECE66DULL + 0xBULL) & 0xFFFFFFFFFFFFULL;
  return rand48_state;
}
#else
/* ran4 counts up from the seed as it draws; kept apart from my_rseed so
   that ranget() still returns the seed */
static RAND_TLS int ran4_state = 0;
#endif

/*
 * State of the ran1/gasdev generator behind zrand().  It is kept apart
 * from my_rseed, which ran1 would otherwise overwrite on every draw (so
 * ranget() stopped returning the seed), and it is reset by seed_zrand()
 * from raninit()/ranset(), so seeding replays zrand() as it does frand().
 */
static RAND_TLS int zrand_state = 0;
static RAND_TLS int ran1_iy = 0;
static RAND_TLS int ran1_iv[32];		/* NTAB */
static RAND_TLS int gasdev_iset = 0;
static RAND_TLS float gasdev_gset;

static void seed_zrand(int seed)
{
  /* ran1 (Numerical Recipes) initializes from a negative idum and maps
     every non-negative one to 1, so fold the seed into -1..-(2^31-2) */
  unsigned int u = (unsigned int) seed;
  zrand_state = -(int) (u % 2147483646u + 1);
  ran1_iy = 0;
  gasdev_iset = 0;
}

static int auto_seed(void);
static void seed_thread(int seed);

/* called before every draw: a thread that never seeded gets its own seed */
static void check_seeded(void)
{
  if (!rand_seeded) seed_thread(auto_seed());
}

/*
 * Random Number Stuff.....
 */

int raninit()
{
  /* the load-time seed is an auto-seed like dl_srand 0 */
  return ranset(0);
}

/*
 * ranset(int seed)
 *   If seed > 0: use that seed directly
 *   If seed <= 0: auto-seed from system entropy (as raninit does)
 *   Returns the seed that was used.  An auto-chosen seed is always
 *   positive (1..2^31-1), so passing it back to ranset() replays it.
 *   Only the calling thread's generators are seeded.
 */

int ranset(int seed)
{
    if (seed <= 0) seed = auto_seed();
    seed_thread(seed);

    /* nothing here draws from libc's rand(), but other code in the process
       may (stim2 modules do); that state is shared by all threads */
    srand(seed);

    return seed;
}

/* choose a seed in 1..2^31-1 from system entropy */
static int auto_seed(void)
{
    int seed = 1234567;		/* if there is no entropy to be had */

#ifdef _WIN32
    __int64 timeval;
    if (QueryPerformanceCounter((LARGE_INTEGER *) &timeval))
        seed = (int) timeval;
    else
        seed = (int) time(NULL);
#elif defined(LINUX) || defined(MACOS) || defined(FREEBSD)
    FILE *fp;
    if ((fp = fopen("/dev/urandom", "r")) != NULL) {
        if (fread(&seed, sizeof(int), 1, fp) != 1) seed = 1234567;
        fclose(fp);
    }
#else
    struct timeval time;
    struct timezone tz;
    gettimeofday(&time, &tz);
    seed = (int) ((time.tv_sec*time.tv_sec) + time.tv_usec);
#endif

    /* threads can start within one clock tick, so mix in something that
       differs between live threads: where this thread's state is stored */
    seed ^= (int) ((unsigned int) ((size_t) &rand_seeded >> 3) * 2654435761u);

    /* fold into 1..2^31-1: seeds <= 0 mean "auto", so a negative
       auto-seed could never be passed back to replay a run */
    return (int) ((unsigned int) seed % 2147483647u) + 1;
}

/* seed all of this thread's generators */
static void seed_thread(int seed)
{
    my_rseed = seed;
#if !defined(OS2) && !defined(_WIN32)
    seed_rand48(seed);
#else
    ran4_state = seed;
#endif
    seed_zrand(seed);
    rand_seeded = 1;
}

/*
 * ranget() - return this thread's current seed value
 */
int ranget(void)
{
    check_seeded();
    return my_rseed;
}

int ran(int n)
{
  check_seeded();
#if defined (OS2) || defined(_WIN32)
  return((int) (ran4(&ran4_state) * n));
#else
  if (!n) return 0;
  return((long) (next_rand48() >> 17) % n);	/* lrand48() % n */
#endif
}

/***********************************************************/
/* ran_range(int lo, int hi)                               */
/*   returns a uniformly distributed int between lo and hi */
/***********************************************************/
int ran_range (int lo, int hi)
{
  int r;

  if (lo >= hi) return (lo);
  r = hi - lo + 1;	/* no. of nos. in range hi thru lo */
  
  return(lo+ran(r));
}

/***********************************************************/
/* frand()                                                 */
/*   returns a uniformly distributed float between 0 and 1 */
/***********************************************************/
float
frand()
{
  check_seeded();
#if defined (OS2) || defined (_WIN32)
  return(ran4(&ran4_state));
#else
  return((float) (next_rand48() / 281474976710656.0));	/* drand48() */
#endif
}


/***********************************************************/
/* zrand()                                                 */
/*   return a pseudo normally distributed random number    */
/***********************************************************/
float 
zrand()
{
  check_seeded();
  return(gasdev(&zrand_state));
}

/***********************************************************/
/* rand_fill()                                             */
/*   fill up array buff with ints between 0 and n in       */
/*   random order                                          */
/***********************************************************/
void rand_fill(int n, int buff[])
{
  int i,pos;	
  for (i = 0; i < n; i++) buff[i] = -1;
  
  for (i = 0; i < n; i++) {
    while (buff[(pos = ran(n))] != -1);
    buff[pos] = i;
  }
}


/*************************************************************************
 *            Floyd's Algorithm for Choosing Random Numbers
 *
 * void choose_rands(int m, int n, int buff[]);
 *
 *************************************************************************/

typedef struct _llelt {
  int val;
  struct _llelt *prev;
  struct _llelt *next;
} LLELT;

typedef struct _llist {
  int nused;
  int nalloced;
  LLELT *lelts;
  LLELT *first;
} LLIST;

static LLIST *llist_create(int n);
static LLELT *llist_find(LLIST *, int val);
static void   llist_destroy(LLIST *);
static void   llist_insertBefore(LLIST *, LLELT *lelt, int val);
static void   llist_insertAfter(LLIST *, LLELT *lelt, int val);

void rand_choose(int m, int n, int buff[])
{
  LLIST *list;
  LLELT *lelt;

  int i, j, t;

  list = llist_create(n);

  for (j = m-n+1; j <= m; j++) {
    t = ran(j);
    for (lelt = list->first; lelt != NULL; lelt = lelt->next) {
      if (lelt->val == t) break;
    }
    if (!lelt) llist_insertBefore(list, list->first, t);
    else llist_insertAfter(list, lelt, j-1);
  }

  /* Copy the linked list into the buffer */
  for (i = 0, lelt = list->first; lelt != NULL; lelt = lelt->next) {
    buff[i++] = lelt->val;
  }

  llist_destroy(list);
}


static LLIST *llist_create(int n)
{
  LLIST *list = (LLIST *) calloc(1, sizeof(LLIST));
  LLELT *elts = (LLELT *) calloc(n, sizeof(LLELT));

  list->nalloced = n;
  list->nused = 0;
  list->lelts = elts;
  list->first = NULL;
  return list;
}

static void llist_destroy(LLIST *list)
{
  if (!list) return;
  if (list->lelts) free((void *) list->lelts);
  free((void *) list);
}

static LLELT *llist_find(LLIST *list, int val) 
{
  LLELT *lelt;

  for (lelt = list->first; lelt != NULL; lelt = lelt->next) {
    if (val == lelt->val) return lelt;
  }

  return NULL;
}

static void llist_insertBefore(LLIST *list, LLELT *elt, int val)
{
  LLELT *newelt = &(list->lelts[(list->nused)++]);

  newelt->val = val;
  newelt->next = elt;

  if (elt) {
    newelt->prev = elt->prev;
    elt->prev = newelt;
  }
  else {
    list->first = newelt;
    newelt->prev = NULL;
  }

  if (!newelt->prev) list->first = newelt;
}

static void llist_insertAfter(LLIST *list, LLELT *elt, int val)
{
  LLELT *newelt = &(list->lelts[(list->nused)++]);

  newelt->val = val;
  newelt->prev = elt;

  if (elt) {
    newelt->next = elt->next;
    elt->next = newelt;
  }
  else {
    list->first = newelt;
    newelt->next = NULL;
  }

  if (!newelt->prev) list->first = newelt;
}

/***********************************************************************/
/*                    Imported from Numerical Recipes                  */
/***********************************************************************/

#define IA 16807
#define IM 2147483647
#define AM (1.0/IM)
#define IQ 127773
#define IR 2836
#define NTAB 32
#define NDIV (1+(IM-1)/NTAB)
#define EPS 1.2e-7
#define RNMX (1.0-EPS)

static float ran1(int *idum)
{
	int j;
	int k;
	int *iv = ran1_iv;	/* file-scope so seed_zrand() can reset it */
	float temp;

	if (*idum <= 0 || !ran1_iy) {
		if (-(*idum) < 1) *idum=1;
		else *idum = -(*idum);
		for (j=NTAB+7;j>=0;j--) {
			k=(*idum)/IQ;
			*idum=IA*(*idum-k*IQ)-IR*k;
			if (*idum < 0) *idum += IM;
			if (j < NTAB) iv[j] = *idum;
		}
		ran1_iy=iv[0];
	}
	k=(*idum)/IQ;
	*idum=IA*(*idum-k*IQ)-IR*k;
	if (*idum < 0) *idum += IM;
	j=ran1_iy/NDIV;
	ran1_iy=iv[j];
	iv[j] = *idum;
	if ((temp=AM*ran1_iy) > RNMX) return RNMX;
	else return temp;
}
#undef IA
#undef IM
#undef AM
#undef IQ
#undef IR
#undef NTAB
#undef NDIV
#undef EPS
#undef RNMX

static float ran4(int *idum)
{
	void psdes(unsigned int *lword, unsigned int *irword);
	unsigned int irword,itemp,lword;
	static RAND_TLS int idums = 0;

	static unsigned int jflone = 0x3f800000;
	static unsigned int jflmsk = 0x007fffff;

	if (*idum < 0) {
		idums = -(*idum);
		*idum=1;
	}
	irword=(*idum);
	lword=idums;
	psdes(&lword,&irword);
	itemp=jflone | (jflmsk & irword);
	++(*idum);
	return (*(float *)&itemp)-1.0;
}


static float gasdev(int *idum)
{
  float fac,rsq,v1,v2;

  if  (gasdev_iset == 0) {
    do {
      v1=2.0*ran1(idum)-1.0;
      v2=2.0*ran1(idum)-1.0;
      rsq=v1*v1+v2*v2;
    } while (rsq >= 1.0 || rsq == 0.0);
    fac=sqrt(-2.0*log(rsq)/rsq);
    gasdev_gset=v1*fac;
    gasdev_iset=1;
    return v2*fac;
  } else {
    gasdev_iset=0;
    return gasdev_gset;
  }
}

#define NITER 4

static void psdes(unsigned int *lword, unsigned int *irword)
{
	unsigned int i,ia,ib,iswap,itmph=0,itmpl=0;
	static unsigned int c1[NITER]={
		0xbaa96887L, 0x1e17d32cL, 0x03bcdc3cL, 0x0f33d1b2L};
	static unsigned int c2[NITER]={
		0x4b0f3b58L, 0xe874f0c3L, 0x6955c5a6L, 0x55a7ca46L};

	for (i=0;i<NITER;i++) {
		ia=(iswap=(*irword)) ^ c1[i];
		itmpl = ia & 0xffff;
		itmph = ia >> 16;
		ib=itmpl*itmpl+ ~(itmph*itmph);
		*irword=(*lword) ^ (((ia = (ib >> 16) |
			((ib & 0xffff) << 16)) ^ c2[i])+itmpl*itmph);
		*lword=iswap;
	}
}
#undef NITER
