#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

/* 仅由 API smoke 注入测试副本：保护主线程栈底，保留栈顶 1 MiB，并写入验收凭据以防约束未生效却误判通过。 */
__attribute__((constructor)) static void limit_main_stack(void) {
  const size_t limit = 1024 * 1024;
  const uintptr_t top = (uintptr_t)pthread_get_stackaddr_np(pthread_self());
  const size_t size = pthread_get_stacksize_np(pthread_self());
  char marker;
  if (!pthread_main_np() || size == 0 || (uintptr_t)&marker < top - limit) _exit(90);
  const size_t protected_bytes = size > limit ? size - limit : 0;
  if (protected_bytes && mprotect((void *)(top - size), protected_bytes, PROT_NONE) != 0) {
    perror("MoviePilot test stack guard");
    _exit(91);
  }
  const char *home = getenv("HOME");
  if (!home) _exit(92);
  char path[PATH_MAX];
  int length = snprintf(path, sizeof(path), "%s/Library/Caches/MoviePilotTestStack.json", home);
  if (length < 0 || (size_t)length >= sizeof(path)) _exit(93);
  FILE *receipt = fopen(path, "w");
  if (!receipt) _exit(94);
  if (fprintf(receipt, "{\"limitBytes\":%zu,\"allocatedBytes\":%zu,\"protectedBytes\":%zu}\n",
              limit, size, protected_bytes) < 0 || fclose(receipt) != 0) _exit(95);
  fprintf(stderr, "MoviePilot test main stack: %zu bytes protected, %zu bytes available\n", protected_bytes, limit);
}
