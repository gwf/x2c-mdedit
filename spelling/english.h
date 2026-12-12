#pragma once

int md_english_available(void);
int md_english_contains(const char *word);

// Return up to three borrowed lowercase dictionary entries in rank order.
int md_english_suggest(const char *word, const char **out);
