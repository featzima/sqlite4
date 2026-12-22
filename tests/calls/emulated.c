/* What the test program needs where it runs as Android's code on Linux, without a dynamic linker. The library's own code is
** the same as on a phone. */
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

/* Android's log, which only a panic writes to */
int __android_log_write(int priority, const char *tag, const char *text){ return 0; }
int __android_log_print(int priority, const char *tag, const char *format, ...){ return 0; }

/* A 32-bit program asks at its start which kind of processor it should see, and Docker refuses that. */
int __wrap_personality(unsigned long wanted){ return 0; }

/* Docker emulates 32-bit processors. Its emulator sometimes says that an address is bad while another thread maps or
** unmaps memory, also in a program that has nothing of this library: 1 in 200,000 calls or so. A really bad address stays
** bad, so it still ends in an error here. */
#define AGAIN(call) { \
  int times = 0, result; \
  do result = (int)(call); while( result<0 && errno==EFAULT && ++times<100 ); \
  return result; \
}
int __real_openat(int, const char*, int, ...);
int __real_fstat(int, struct stat*);
ssize_t __real_readlink(const char*, char*, size_t);
ssize_t __real_pread64(int, void*, size_t, off64_t);
int __wrap_openat(int folder, const char *path, int how, mode_t mode) AGAIN(__real_openat(folder, path, how, mode))
int __wrap_fstat(int file, struct stat *to) AGAIN(__real_fstat(file, to))
ssize_t __wrap_readlink(const char *path, char *to, size_t size) AGAIN(__real_readlink(path, to, size))
ssize_t __wrap_pread64(int file, void *to, size_t size, off64_t at) AGAIN(__real_pread64(file, to, size, at))
