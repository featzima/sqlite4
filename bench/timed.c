/* timed INPUT COMMAND...: runs the command with INPUT as its input, and prints how many microseconds of processor time
** it took. bench/phase2.py uses it on Android, whose own `time` counts in hundredths of a second. */
#include <fcntl.h>
#include <stdio.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv){
  struct rusage used;
  int status;
  pid_t child = argc>2 ? fork() : -1;
  if( child==0 ){
    dup2(open(argv[1], O_RDONLY), 0);
    dup2(open("/dev/null", O_WRONLY), 1);
    execv(argv[2], argv+2);
    _exit(127);
  }
  if( child<0 || wait4(child, &status, 0, &used)!=child || status!=0 ) return 1;
  printf("%ld\n", (used.ru_utime.tv_sec + used.ru_stime.tv_sec)*1000000L + used.ru_utime.tv_usec + used.ru_stime.tv_usec);
  return 0;
}
