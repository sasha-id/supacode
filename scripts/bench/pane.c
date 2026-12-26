// Runs in every benchmark terminal in place of a shell. It paints three bands the
// helper can recognise in a captured frame:
//   top    white while the pane has keyboard focus, else black
//   middle flips between white and black on every key
//   bottom the pane's identity colour
// With the role "noise" it prints text at a fixed rate instead.
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

static const char *colours[] = {"255;0;0", "0;255;0", "0;0;255", "255;255;0", "0;255;255", "255;0;255"};
static volatile sig_atomic_t resized = 1;
static void on_resize(int sig) { (void)sig; resized = 1; }

static void emit(const char *bytes, size_t length) {
  while (length > 0) {
    ssize_t written = write(1, bytes, length);
    if (written <= 0) return;
    bytes += written;
    length -= (size_t)written;
  }
}

static void band(int from, int to, int columns, const char *rgb) {
  static char out[1 << 17];
  size_t used = 0;
  for (int row = from; row <= to && used + (size_t)columns + 64 < sizeof out; row++) {
    used += (size_t)snprintf(out + used, 64, "\x1b[%d;1H\x1b[48;2;%sm", row, rgb);
    memset(out + used, ' ', (size_t)columns);
    used += (size_t)columns;
  }
  emit(out, used);
}

static void noise(void) {
  char line[512];
  for (unsigned long count = 0;; count++) {
    for (int index = 0; index < 40; index++) {
      int length = snprintf(line, sizeof line,
                            "\x1b[3%lum%08lx the quick brown fox jumps over the lazy dog %d\x1b[0m\r\n",
                            count % 7 + 1, count * 2654435761UL, index);
      emit(line, (size_t)length);
    }
    usleep(16000);  // about 2,400 lines a second
  }
}

int main(void) {
  const char *state = getenv("BENCH_STATE");
  if (!state) return 1;
  char path[1024], role[32] = "", cwd[1024] = "";

  // Claim the next pane number; O_EXCL makes concurrent starts safe.
  int number = 0;
  for (;; number++) {
    snprintf(path, sizeof path, "%s/pane-%d", state, number);
    int claim = open(path, O_CREAT | O_EXCL | O_WRONLY, 0600);
    if (claim < 0) continue;
    char next[1024];
    snprintf(next, sizeof next, "%s/role", state);
    int file = open(next, O_RDONLY);
    if (file >= 0) {
      ssize_t length = read(file, role, sizeof role - 1);
      role[length > 0 ? length : 0] = 0;
      close(file);
    }
    getcwd(cwd, sizeof cwd);
    dprintf(claim, "%d %s %s\n", number % 6, strncmp(role, "noise", 5) ? "solid" : "noise", cwd);
    close(claim);
    break;
  }

  struct termios raw;
  tcgetattr(0, &raw);
  cfmakeraw(&raw);
  tcsetattr(0, TCSANOW, &raw);
  if (!strncmp(role, "noise", 5)) noise();

  signal(SIGWINCH, on_resize);
  emit("\x1b[?25l\x1b[?1004h", 14);
  int focused = 0, flipped = 0, rows = 24, columns = 80;
  for (;;) {
    int third = rows / 3;
    if (resized) {
      resized = 0;
      struct winsize size;
      if (ioctl(1, TIOCGWINSZ, &size) == 0 && size.ws_row > 2) {
        rows = size.ws_row;
        columns = size.ws_col;
        // The helper reads this to give both apps the same grid.
        snprintf(path, sizeof path, "%s/size-%d", state, number);
        FILE *file = fopen(path, "w");
        if (file) {
          fprintf(file, "%d %d", columns, rows);
          fclose(file);
        }
      }
      third = rows / 3;
      band(1, third, columns, focused ? "255;255;255" : "0;0;0");
      band(third + 1, 2 * third, columns, flipped ? "255;255;255" : "0;0;0");
      band(2 * third + 1, rows, columns, colours[number % 6]);
    }
    struct pollfd input = {.fd = 0, .events = POLLIN};
    if (poll(&input, 1, -1) < 0) continue;
    char bytes[256];
    ssize_t length = read(0, bytes, sizeof bytes);
    if (length <= 0) return 0;
    for (ssize_t index = 0; index < length; index++) {
      if (bytes[index] == 0x1b && index + 2 < length && bytes[index + 1] == '[') {
        if (bytes[index + 2] == 'I' || bytes[index + 2] == 'O') {
          focused = bytes[index + 2] == 'I';
          band(1, third, columns, focused ? "255;255;255" : "0;0;0");
        }
        index += 2;
      } else if (bytes[index] == 'x') {
        flipped = !flipped;
        band(third + 1, 2 * third, columns, flipped ? "255;255;255" : "0;0;0");
      }
    }
  }
}
