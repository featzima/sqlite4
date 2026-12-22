/* What this folder's program needs on 32-bit processors, and neither clang nor Android has there: 128-bit numbers as floats,
** and rounding to even. The C library uses none of it, or it wouldn't link. */
#include <math.h>
#include <stdint.h>

/* Clang passes a 128-bit number like these two halves. The highest 64 bits are enough to round once and rightly, if the
** last of them also says whether anything below them is lost. */
#define CONVERSION(F, scale, unsigned_name, signed_name) \
  F unsigned_name(uint64_t low, uint64_t high){ \
    int below = high ? 64-__builtin_clzll(high) : 0; \
    uint64_t top = below==0 ? low : below==64 ? high : high<<(64-below) | low>>below; \
    uint64_t lost = below==0 ? 0 : low<<(64-below); \
    return scale((F)(top | (lost!=0)), below); \
  } \
  F signed_name(uint64_t low, uint64_t high){ \
    return high>>63 ? -unsigned_name(-low, ~high+(low==0)) : unsigned_name(low, high); \
  }
CONVERSION(double, ldexp, __floatuntidf, __floattidf)
CONVERSION(float, ldexpf, __floatuntisf, __floattisf)

double roundeven(double x){ return rint(x); }
float roundevenf(float x){ return rintf(x); }
