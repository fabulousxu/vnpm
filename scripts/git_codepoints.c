/* Test-only data generator for stateless encodings. No product FFI.
 * Each record is a little-endian 24-bit Unicode scalar, a length and
 * exactly that many output bytes. An unrepresentable scalar has no row.
 */
#include <errno.h>
#include <iconv.h>
#include <stdint.h>
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    iconv_t conv = iconv_open(argv[1], "UTF-32LE");
    if (conv == (iconv_t)-1) {
        perror("iconv_open");
        return 3;
    }
    for (uint32_t cp = 0; cp <= 0x10ffff; cp++) {
        if (0xd800 <= cp && cp <= 0xdfff) continue;
        char block[] = {(char)cp, (char)(cp >> 8), (char)(cp >> 16), 0};
        char out[16], *source = block, *target = out;
        size_t left = sizeof(block), room = sizeof(out);
        size_t result = iconv(conv, &source, &left, &target, &room);
        if (result == (size_t)-1) {
            if (errno != EILSEQ || target != out || left != sizeof(block)) return 4;
        } else {
            if (left || target - out > 4) return 5;
            size_t count = (size_t)(target - out);
            if (fwrite(block, 1, 3, stdout) != 3 || fputc((int)count, stdout) == EOF ||
                fwrite(out, 1, count, stdout) != count) return 6;
        }
        char *before_reset = target;
        if (iconv(conv, NULL, NULL, &target, &room) == (size_t)-1 || target != before_reset) {
            fprintf(stderr, "Buffered output for %s at U+%04X\n", argv[1], (unsigned)cp);
            return 7;
        }
    }
    return iconv_close(conv) || fflush(stdout);
}
