// What translated programs need from C: names for types and operators, memory, and a way to end the program.
//
// The meaning of each operator is in Rattle's logic/semantics/language/src/Operators.antt. No proof covers this file.

#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <sched.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#ifdef __ANDROID__
#include <android/log.h>
#endif

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef unsigned __int128 u128;
typedef int8_t i8;
typedef int16_t i16;
typedef int32_t i32;
typedef int64_t i64;
typedef __int128 i128;
typedef u8 *ptr;
typedef struct {} empty;

_Static_assert(sizeof(void *) == 8 && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__,
               "the proofs are for 64-bit little-endian processors");

// ---- Marks of functions, which come from the source and only affect speed

#define INLINE inline
#define ALWAYS_INLINE __attribute__((always_inline)) inline
#define NEVER_INLINE __attribute__((noinline))
#define COLD __attribute__((cold))
#define NO_RETURN __attribute__((cold, noreturn))

// ---- What a program has run, for tests/language. Only a translation with --uses has these marks.

#ifdef RT_USES
static u8 rt_used[RT_USES];
#define USED(number) __atomic_store_n(&rt_used[number], 1, __ATOMIC_RELAXED)

// Writes each construct of the program into the file $RT_USED, with a + if it ran and a - otherwise.
static void rt_write_uses(void) {
  const char *name = getenv("RT_USED");
  FILE *file = name ? fopen(name, "w") : NULL;
  if (file == NULL) return;
  for (int i = 0; i < RT_USES; i++) fprintf(file, "%c %s\n", rt_used[i] ? '+' : '-', rt_uses[i]);
  fclose(file);
}
#else
static inline void rt_write_uses(void) {}
#endif

// ---- Ends of the program

static _Noreturn __attribute__((cold)) void rt_stop(void) {
  rt_write_uses();
  abort();
}

static _Noreturn __attribute__((cold)) void rt_end(const char *why) {
  fprintf(stderr, "%s\n", why);
#ifdef __ANDROID__
  __android_log_write(ANDROID_LOG_FATAL, "rattle", why);
#endif
  rt_stop();
}
static _Noreturn __attribute__((cold)) void rt_user_abort(void) { rt_stop(); }
static _Noreturn __attribute__((cold)) void rt_heap_overflow(void) { rt_end("out of memory"); }
static _Noreturn __attribute__((cold)) void rt_stack_overflow(void) { rt_end("the stack is full"); }
static _Noreturn __attribute__((cold)) void rt_type_overflow(void) { rt_end("a type nests too deeply"); }
static _Noreturn __attribute__((cold)) void rt_table_overflow(void) { rt_end("there is no room for a table"); }

// A proof rules out that the program gets here. A checked build tests it, to find mistakes in the translation.
#ifdef RT_CHECKED
#define UNREACHABLE() rt_end("a place that a proof rules out was reached")
#else
#define UNREACHABLE() __builtin_unreachable()
#endif

// ---- Bytes. Copies have no alignment and no aliasing rules, and clang turns each into one instruction.

#define LOAD(T, from) ({ T t_; __builtin_memcpy(&t_, (from), sizeof t_); t_; })
#define PUT(T, to, value) do { T t_ = (value); __builtin_memcpy((to), &t_, sizeof t_); } while (0)
#define CONVERT(To, From, value) ({ From f_ = (value); To t_; __builtin_memcpy(&t_, &f_, sizeof t_); t_; })
#define FILL(to, byte, count) __builtin_memset((to), (byte), (count))
// For a value whose bytes may be anything. Zeros cost nothing in a small one, and a large one stays as it is.
#define ANY_VALUE(v) do { \
    if (sizeof(v) <= 256) __builtin_memset(&(v), 0, sizeof(v)); else __asm__("" : "=m"(v)); } while (0)
#define BLACK_BOX(T, value) ({ T t_ = (value); __asm__ volatile("" : : "r"(&t_) : "memory"); t_; })

static inline empty rt_copy_bytes(ptr to, const u8 *from, u64 size) { memmove(to, from, size); return (empty){}; }
static inline empty rt_copy_nonoverlapping(ptr to, const u8 *from, u64 size) { memcpy(to, from, size); return (empty){}; }
static inline empty rt_fill_bytes(ptr to, u8 byte, u64 size) { memset(to, byte, size); return (empty){}; }
static inline i8 rt_compare_bytes(const u8 *a, const u8 *b, u64 size) {
  int order = memcmp(a, b, size);
  return (i8)((order > 0) - (order < 0));
}

// ---- Integers

#define LEAST(T) ((T)((T)-1 < 0 ? (T)((u128)1 << (sizeof(T) * 8 - 1)) : 0))
#define MOST(T) ((T)~LEAST(T))

#define FOR_UNSIGNED(W) \
  static inline u##W rotate_left_##W(u##W a, u32 n) { return n ? (u##W)((a << n) | (a >> (W - n))) : a; } \
  static inline u##W rotate_right_##W(u##W a, u32 n) { return n ? (u##W)((a >> n) | (a << (W - n))) : a; } \
  static inline u##W funnel_shl_##W(u##W high, u##W low, u32 n) { return n ? (u##W)((high << n) | (low >> (W - n))) : high; } \
  static inline u##W funnel_shr_##W(u##W high, u##W low, u32 n) { return n ? (u##W)((low >> n) | (high << (W - n))) : low; }
FOR_UNSIGNED(8) FOR_UNSIGNED(16) FOR_UNSIGNED(32) FOR_UNSIGNED(64) FOR_UNSIGNED(128)

#define FOR_COUNTS(W) \
  static inline u32 leading_zeros_##W(u##W a) { return a ? (u32)__builtin_clzll(a) - (64 - W) : W; } \
  static inline u32 trailing_zeros_##W(u##W a) { return a ? (u32)__builtin_ctzll(a) : W; } \
  static inline u32 count_ones_##W(u##W a) { return (u32)__builtin_popcountll(a); }
FOR_COUNTS(8) FOR_COUNTS(16) FOR_COUNTS(32) FOR_COUNTS(64)
static inline u32 leading_zeros_128(u128 a) { return a >> 64 ? leading_zeros_64((u64)(a >> 64)) : 64 + leading_zeros_64((u64)a); }
static inline u32 trailing_zeros_128(u128 a) { return (u64)a ? trailing_zeros_64((u64)a) : 64 + trailing_zeros_64((u64)(a >> 64)); }
static inline u32 count_ones_128(u128 a) { return count_ones_64((u64)a) + count_ones_64((u64)(a >> 64)); }

static inline u8 swap_bytes_8(u8 a) { return a; }
static inline u16 swap_bytes_16(u16 a) { return __builtin_bswap16(a); }
static inline u32 swap_bytes_32(u32 a) { return __builtin_bswap32(a); }
static inline u64 swap_bytes_64(u64 a) { return __builtin_bswap64(a); }
static inline u128 swap_bytes_128(u128 a) { return ((u128)__builtin_bswap64((u64)a) << 64) | __builtin_bswap64((u64)(a >> 64)); }
static inline u8 reverse_bits_8(u8 a) { return __builtin_bitreverse8(a); }
static inline u16 reverse_bits_16(u16 a) { return __builtin_bitreverse16(a); }
static inline u32 reverse_bits_32(u32 a) { return __builtin_bitreverse32(a); }
static inline u64 reverse_bits_64(u64 a) { return __builtin_bitreverse64(a); }
static inline u128 reverse_bits_128(u128 a) { return ((u128)reverse_bits_64((u64)a) << 64) | reverse_bits_64((u64)(a >> 64)); }

#define FOR_EACH(T) \
  static inline T add_saturating_##T(T a, T b) { \
    T r; return __builtin_add_overflow(a, b, &r) ? (b < 0 ? LEAST(T) : MOST(T)) : r; } \
  static inline T sub_saturating_##T(T a, T b) { \
    T r; return __builtin_sub_overflow(a, b, &r) ? ((T)-1 < 0 && b < 0 ? MOST(T) : LEAST(T)) : r; } \
  static inline T mul_saturating_##T(T a, T b) { \
    T r; return __builtin_mul_overflow(a, b, &r) ? ((a < 0) != (b < 0) ? LEAST(T) : MOST(T)) : r; } \
  static inline void overflowing_add_##T(T a, T b, T *low, bool *high) { *high = __builtin_add_overflow(a, b, low); } \
  static inline void overflowing_sub_##T(T a, T b, T *low, bool *high) { *high = __builtin_sub_overflow(a, b, low); } \
  static inline void overflowing_mul_##T(T a, T b, T *low, bool *high) { *high = __builtin_mul_overflow(a, b, low); } \
  static inline void overflowing_add_##T##_carry(T a, T b, bool c, T *low, bool *high) { \
    T sum; bool first = __builtin_add_overflow(a, b, &sum), second = __builtin_add_overflow(sum, (T)c, low); \
    *high = first != second; } \
  static inline void overflowing_sub_##T##_carry(T a, T b, bool c, T *low, bool *high) { \
    T rest; bool first = __builtin_sub_overflow(a, b, &rest), second = __builtin_sub_overflow(rest, (T)c, low); \
    *high = first != second; }
FOR_EACH(u8) FOR_EACH(u16) FOR_EACH(u32) FOR_EACH(u64) FOR_EACH(u128)
FOR_EACH(i8) FOR_EACH(i16) FOR_EACH(i32) FOR_EACH(i64) FOR_EACH(i128)

#define FOR_SIGNED(T, U) \
  static inline T div_wrapping_##T(T a, T b) { return b == -1 ? (T)-(U)a : (T)(a / b); } \
  static inline T rem_wrapping_##T(T a, T b) { return b == -1 ? 0 : (T)(a % b); } \
  static inline T div_saturating_##T(T a, T b) { return b == -1 ? (a == LEAST(T) ? MOST(T) : (T)-a) : (T)(a / b); } \
  static inline T rem_saturating_##T(T a, T b) { return b == -1 ? 0 : (T)(a % b); }
FOR_SIGNED(i8, u8) FOR_SIGNED(i16, u16) FOR_SIGNED(i32, u32) FOR_SIGNED(i64, u64) FOR_SIGNED(i128, u128)

#define FOR_WIDENING(T, U, Twice, W) \
  static inline void widening_mul_##T##_plus(T a, T b, T c, T d, U *low, T *high) { \
    Twice both = (Twice)a * (Twice)b + (Twice)c + (Twice)d; *low = (U)both; *high = (T)(both >> W); } \
  static inline void widening_mul_##T(T a, T b, U *low, T *high) { widening_mul_##T##_plus(a, b, 0, 0, low, high); }
FOR_WIDENING(u8, u8, u32, 8) FOR_WIDENING(u16, u16, u32, 16) FOR_WIDENING(u32, u32, u64, 32) FOR_WIDENING(u64, u64, u128, 64)
FOR_WIDENING(i8, u8, i32, 8) FOR_WIDENING(i16, u16, i32, 16) FOR_WIDENING(i32, u32, i64, 32) FOR_WIDENING(i64, u64, i128, 64)

#define COMPARE_EXCHANGE(T, at, expected, new, success, failure) \
  ({ T old_ = (expected); __atomic_compare_exchange_n((T *)(at), &old_, (new), false, success, failure); old_; })

// ---- Floats

static inline float float_from_bits(u64 bits) { return CONVERT(float, u32, (u32)bits); }
static inline double double_from_bits(u64 bits) { return CONVERT(double, u64, bits); }

#define FOR_FLOATS(T, S, Bits, NaN) \
  static inline T T##_abs(T a) { return __builtin_fabs##S(a); } \
  static inline T T##_sqrt(T a) { return __builtin_sqrt##S(a); } \
  static inline T T##_canonical(T a) { return a != a ? CONVERT(T, Bits, NaN) : a; } \
  static inline T T##_toward_zero(T a) { return __builtin_trunc##S(a); } \
  static inline T T##_toward_negative(T a) { return __builtin_floor##S(a); } \
  static inline T T##_toward_positive(T a) { return __builtin_ceil##S(a); } \
  static inline T T##_ties_away(T a) { return __builtin_round##S(a); } \
  static inline T T##_ties_even(T a) { return __builtin_roundeven##S(a); } \
  static inline T T##_rem(T a, T b) { return fmod##S(a, b); } \
  static inline T T##_mul_add(T a, T b, T c) { return __builtin_fma##S(a, b, c); } \
  static inline T T##_copy_sign(T a, T b) { return __builtin_copysign##S(a, b); } \
  static inline T T##_min(T a, T b) { return a != a || b < a ? b : a; } \
  static inline T T##_max(T a, T b) { return a != a || a < b ? b : a; } \
  static inline T T##_extreme(bool wants_least, T a, T b) { \
    if (a != a || b != b) return CONVERT(T, Bits, NaN); \
    return (a < b || (a == b && __builtin_signbit(a))) == wants_least ? a : b; } \
  static inline T T##_minimum(T a, T b) { return T##_extreme(true, a, b); } \
  static inline T T##_maximum(T a, T b) { return T##_extreme(false, a, b); }
FOR_FLOATS(float, f, u32, 0x7fc00000u) FOR_FLOATS(double, , u64, 0x7ff8000000000000ull)

// Drops the fraction and stops at the ends of the range. A NaN gives 0. The limits are powers of two, so exact, but
// 2 ** 128 is infinite as a float.
#define FOR_SATURATING(Name, F, T, W, is_signed) \
  static inline T saturate_##Name##_##T(F a) { \
    F limit = 2 * (F)((u128)1 << (W - 1 - is_signed)); \
    if (a != a) return 0; \
    if (a >= limit) return MOST(T); \
    if (is_signed ? a < -limit : a <= 0) return LEAST(T); \
    return (T)a; }
#define FOR_FORMAT(Name, F) \
  FOR_SATURATING(Name, F, u8, 8, 0) FOR_SATURATING(Name, F, u16, 16, 0) FOR_SATURATING(Name, F, u32, 32, 0) \
  FOR_SATURATING(Name, F, u64, 64, 0) FOR_SATURATING(Name, F, u128, 128, 0) FOR_SATURATING(Name, F, i8, 8, 1) \
  FOR_SATURATING(Name, F, i16, 16, 1) FOR_SATURATING(Name, F, i32, 32, 1) FOR_SATURATING(Name, F, i64, 64, 1) \
  FOR_SATURATING(Name, F, i128, 128, 1)
FOR_FORMAT(f32, float) FOR_FORMAT(f64, double)

// ---- Memory. The proofs assume pages of 4 KiB. Phones and Macs may have larger ones, which is fine as long as only
// whole mappings are given back, since the system then rounds both sizes up alike. Rattle's allocator does that.

static ptr rt_map_pages(u64 size) {
  void *found = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  return found == MAP_FAILED ? NULL : found;
}

static empty rt_unmap_pages(ptr start, u64 size) {
  if ((u64)start % (u64)sysconf(_SC_PAGESIZE) != 0 || munmap(start, size) != 0) rt_end("part of a mapping was unmapped");
  return (empty){};
}

static ptr rt_remap_pages(ptr start, u64 size, u64 new_size) {
  ptr moved = rt_map_pages(new_size);
  if (moved == NULL) return NULL;
  memcpy(moved, start, size < new_size ? size : new_size);
  rt_unmap_pages(start, size);
  return moved;
}

// ---- Threads

static inline empty rt_prefetch(void) { return (empty){}; }
static inline empty rt_fence(void) { __atomic_thread_fence(__ATOMIC_SEQ_CST); return (empty){}; }
static inline empty rt_spin_loop(void) {
#ifdef __aarch64__
  __asm__ volatile("yield");
#else
  __asm__ volatile("pause");
#endif
  return (empty){};
}

// A thread waits as long as a word has the value that it expects. Waits may also end for no reason, so all words
// whose addresses share a queue can wake each other. Waking reads no memory, since the word may be gone by then.
static struct rt_queue { pthread_mutex_t lock; pthread_cond_t changed; } rt_queues[64] =
    {[0 ... 63] = {PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER}};

static struct rt_queue *rt_queue_of(ptr word) { return &rt_queues[(u64)word / 4 % 64]; }

static empty rt_wait(ptr word, u32 expected) {
  struct rt_queue *queue = rt_queue_of(word);
  pthread_mutex_lock(&queue->lock);
  if (__atomic_load_n((const u32 *)word, __ATOMIC_SEQ_CST) == expected) pthread_cond_wait(&queue->changed, &queue->lock);
  pthread_mutex_unlock(&queue->lock);
  return (empty){};
}

static empty rt_wait_for(ptr word, u32 expected, u64 nanoseconds) {
  if (nanoseconds == 0) { sched_yield(); return (empty){}; }
  struct timespec until;
  clock_gettime(CLOCK_REALTIME, &until);
  u64 end = (u64)until.tv_nsec + nanoseconds % 1000000000;
  until.tv_sec += (time_t)(nanoseconds / 1000000000 + end / 1000000000);
  until.tv_nsec = (long)(end % 1000000000);
  struct rt_queue *queue = rt_queue_of(word);
  pthread_mutex_lock(&queue->lock);
  if (__atomic_load_n((const u32 *)word, __ATOMIC_SEQ_CST) == expected)
    pthread_cond_timedwait(&queue->changed, &queue->lock, &until);
  pthread_mutex_unlock(&queue->lock);
  return (empty){};
}

static empty rt_wake(ptr word) {
  struct rt_queue *queue = rt_queue_of(word);
  pthread_mutex_lock(&queue->lock);
  pthread_cond_broadcast(&queue->changed);
  pthread_mutex_unlock(&queue->lock);
  return (empty){};
}

struct rt_start { ptr entry, argument; };

static void *rt_run(void *from) {
  struct rt_start start = *(struct rt_start *)from;
  free(from);
  ((empty (*)(ptr))start.entry)(start.argument);
  return NULL;
}

// The new thread gets as much stack as Linux gives a program, unless the caller says how much.
static bool rt_spawn(ptr entry, ptr argument, u64 stack_size) {
  pthread_t thread;
  pthread_attr_t options;
  struct rt_start *start = malloc(sizeof *start);
  if (start == NULL) return false;
  *start = (struct rt_start){entry, argument};
  if (stack_size == 0) stack_size = 8 << 20;
  bool started = pthread_attr_init(&options) == 0;
  if (started) {
    started = pthread_attr_setdetachstate(&options, PTHREAD_CREATE_DETACHED) == 0 &&
              pthread_attr_setstacksize(&options, (stack_size + 65535) / 65536 * 65536) == 0 &&
              pthread_create(&thread, &options, rt_run, start) == 0;
    pthread_attr_destroy(&options);
  }
  if (!started) free(start);
  return started;
}

// ---- Libraries, which a translation with --exports makes

#ifdef RT_LIBRARY

// A thread of Rattle's own drops its thread locals at its end, among them its part of the heap. A thread that the
// library's caller started needs the system to do that. The first thread local that it uses asks for it. The caller's
// own destructors may still call the library after that. It then starts anew in this thread, and asks again.
static void rt_leave_thread(void);
static _Thread_local bool rt_will_leave;

static void rt_at_thread_end(void *unused) {
  rt_will_leave = false;
  rt_leave_thread();
}

#ifdef __APPLE__
// What clang calls for C++'s thread_local. A key of pthread's would come too late, when the thread locals are gone.
extern void _tlv_atexit(void (*)(void *), void *);
static void rt_ask_for_end(void) { _tlv_atexit(rt_at_thread_end, NULL); }
#else
// Here the destructors of keys come last, in several rounds. Before Android 10, clang keeps thread locals behind a key
// of its own, which it makes at their first use. Within a round the older key comes first, so this one is made earlier.
static pthread_key_t rt_end_key;
static bool rt_has_end_key;
static __attribute__((constructor)) void rt_make_end_key(void) {
  rt_has_end_key = pthread_key_create(&rt_end_key, rt_at_thread_end) == 0;
}
static void rt_ask_for_end(void) {
  if (rt_has_end_key) pthread_setspecific(rt_end_key, &rt_end_key);
}
#endif

static inline void rt_thread_has_locals(void) {
  if (rt_will_leave) return;
  rt_will_leave = true;
  rt_ask_for_end();
}

// What a caller gave as a reference or as bytes, neither of which is ever null.
static inline ptr rt_given(ptr given, const char *otherwise) {
  if (given == NULL) rt_end(otherwise);
  return given;
}
static inline ptr rt_bytes(ptr given, u64 size, const char *otherwise) {
  return given == NULL && size == 0 ? (ptr)1 : rt_given(given, otherwise);
}

#endif

// A `dyn`'s table starts with how many words it has for its impl's parts. Its methods come after them.
static inline const void *dyn_method(ptr words, u32 index) {
  const void *const *entries = (const void *const *)words;
  return entries[((const u64 *)words)[-1] + index];
}

// ---- System calls. They give a count, or an error as a negative number of Linux.

static i64 rt_result(i64 result) {
  if (result >= 0) return result;
#ifdef __linux__
  return -errno;
#else
  // Other systems number the first 34 errors as Linux does, except that these two change places.
  return errno == EAGAIN ? -11 : errno < 35 && errno != EDEADLK ? -errno : -EIO;
#endif
}
static i64 rt_call_read(i64 file, i64 to, i64 size) { return rt_result(read((int)file, (void *)to, (size_t)size)); }
static i64 rt_call_write(i64 file, i64 from, i64 size) { return rt_result(write((int)file, (const void *)from, (size_t)size)); }

// Linux's clock 1 stands still while the system sleeps, and so does macOS's uptime.
static i64 rt_call_clock_gettime(i64 clock, i64 to) {
#ifdef __APPLE__
  clockid_t own = clock == 1 ? CLOCK_UPTIME_RAW : CLOCK_REALTIME;
#else
  clockid_t own = (clockid_t)clock;
#endif
  return rt_result(clock_gettime(own, (struct timespec *)to));
}
static i64 rt_call_nanosleep(i64 time, i64 left) {
  return rt_result(nanosleep((const struct timespec *)time, (struct timespec *)left));
}

// Shows a panic's text. The program ends right after it.
static i64 rt_call_report(i64 from, i64 size) {
#ifdef __ANDROID__
  __android_log_print(ANDROID_LOG_FATAL, "rattle", "%.*s", (int)size, (const char *)from);
#endif
  return rt_result(write(2, (const void *)from, (size_t)size));
}

// ---- A program's arguments: their bytes, and pointers to them. Its environment is empty here.

static const void *rt_inputs[6];

static void rt_begin(int count, char **words) {
  size_t size = 0;
  for (int i = 0; i < count; i++) size += strlen(words[i]) + 1;
  char *bytes = malloc(size + 1), *end = bytes;
  char **pointers = calloc((size_t)count + 2, sizeof *pointers);
  if (bytes == NULL || pointers == NULL) rt_heap_overflow();
  for (int i = 0; i < count; i++) {
    pointers[i] = end;
    end = stpcpy(end, words[i]) + 1;
  }
  rt_inputs[0] = bytes, rt_inputs[1] = rt_inputs[2] = end;
  rt_inputs[3] = pointers, rt_inputs[4] = pointers + count + 1, rt_inputs[5] = pointers + count + 2;
}
