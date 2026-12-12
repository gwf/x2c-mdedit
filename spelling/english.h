#pragma once

int md_english_available(void);

// Return the SCOWL size level of a lowercase word, or zero for no match.
int md_english_level(const char *word);
