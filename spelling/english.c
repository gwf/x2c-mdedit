#include "english.h"
#include <string.h>
#include "english-data.inc"

int md_english_available(void) { return *words != 0; }

// Index every sixteenth word. Within a group the frequency byte precedes each
// NUL-terminated word. No dictionary allocation or startup pass.
int md_english_contains(const char *word) {
    int first = 0, last = sizeof offsets / sizeof *offsets;
    while (first + 1 < last) {
        int mid = (first + last) / 2;
        if (strcmp(words + offsets[mid] + 1, word) <= 0) first = mid;
        else last = mid;
    }
    const char *entry = words + offsets[first];
    for (int i = 0; i < 16 && *entry; i++) {
        int cmp = strcmp(entry + 1, word);
        if (!cmp) return 1;
        if (cmp > 0) break;
        entry += 2 + strlen(entry + 1);
    }
    return 0;
}

// Use adjacent keys as a tie breaker. Coordinates are in half-key widths.
static int nearby(char a, char b) {
    static const char *rows[] = {"qwertyuiop", "asdfghjkl", "zxcvbnm"};
    int x = 0, y = 0;
    for (int i = 0; i < 3; i++) {
        const char *p = strchr(rows[i], a), *q = strchr(rows[i], b);
        if (p) { x += 2 * (p - rows[i]) + i; y += i; }
        if (q) { x -= 2 * (q - rows[i]) + i; y -= i; }
    }
    return x >= -2 && x <= 2 && y >= -1 && y <= 1;
}

enum { MISS = 1000 };

// At the first mismatch try only edits that can still match the lengths.
// The search is bounded to two edits regardless of the word length.
static int cost(const char *a, const char *b, int delta, int edits) {
    if (!edits) return strcmp(a, b) ? MISS : 0;
    const char *start = a;
    while (*a && *a == *b) { a++; b++; }
    if (!*a && !*b) return 0;
    int best = MISS;
    if (*a && delta >= 2 - edits) {
        int drop = a > start && a[-1] == *a ? 13 : 18;
        best = drop + cost(a + 1, b, delta - 1, edits - 1);
    }
    if (*b && delta <= edits - 2) {
        int add = a > start && a[-1] == *b ? 13 : 18;
        int score = add + cost(a, b + 1, delta + 1, edits - 1);
        if (score < best) best = score;
    }
    if (*a && *b && delta > -edits && delta < edits) {
        int sub = cost(a + 1, b + 1, delta, edits - 1);
        if (sub < MISS) {
            sub += nearby(*a, *b) ? 17 : 23;
            if (sub < best) best = sub;
        }
        if (a[1] == b[0] && b[1] == a[0]) {
            int swap = 12 + cost(a + 2, b + 2, delta, edits - 1);
            if (swap < best) best = swap;
        }
    }
    return best;
}

int md_english_suggest(const char *word, const char **out) {
    int length = (int)strlen(word), count = 0, scores[3];
    int edits = length >= 5 ? 2 : 1;
    for (const char *p = words; *p; ) {
        int frequency = *p++;
        const char *candidate = p;
        int n = (int)strlen(p);
        p += n + 1;
        int delta = length - n;
        if (delta < -edits || delta > edits) continue;
        int distance = cost(word, candidate, delta, edits);
        if (!distance || distance >= MISS) continue;
        int score = distance * 2 - frequency;
        int at = 0;
        while (at < count && scores[at] <= score) at++;
        if (at == 3) continue;
        if (count < 3) count++;
        for (int j = count - 1; j > at; j--) {
            scores[j] = scores[j-1];
            out[j] = out[j-1];
        }
        scores[at] = score;
        out[at] = candidate;
    }
    // Do not pad a strong result with distant guesses.
    while (count > 1 && scores[count-1] > scores[0] + 32) count--;
    return count;
}
