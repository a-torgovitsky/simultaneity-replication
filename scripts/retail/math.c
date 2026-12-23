/* Run the historical log and exp routines on binary64 inputs, with no shared runtime dependencies. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int exp_text(void) {
    char line[128];
    while (fgets(line, sizeof line, stdin) != NULL) {
        char *end;
        const double value = strtod(line, &end);
        if (end == line || (*end != '\n' && *end != '\0')) return 1;
        if (printf("%a\n", exp(value)) < 0) return 1;
    }
    return ferror(stdin) || ferror(stdout);
}

int main(int argc, char **argv) {
    if (argc == 1) return exp_text();
    if (argc != 4) return 1;
    const int logarithm = strcmp(argv[1], "log") == 0;
    if (!logarithm && strcmp(argv[1], "exp") != 0) return 1;
    FILE *input = fopen(argv[2], "rb");
    FILE *output = fopen(argv[3], "wb");
    if (!input || !output) return 1;
    double values[8192];
    size_t count;
    while ((count = fread(values, sizeof(double), 8192, input)) > 0) {
        for (size_t i = 0; i < count; ++i) {
            if (!isnan(values[i])) values[i] = logarithm ? log(values[i]) : exp(values[i]);
        }
        if (fwrite(values, sizeof(double), count, output) != count) return 1;
    }
    int failed = ferror(input);
    if (fclose(input) || fclose(output)) failed = 1;
    return failed;
}
