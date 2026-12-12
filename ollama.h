#pragma once

typedef struct MdOllama MdOllama;

// One request to the local Ollama service. No document or editor references.
MdOllama *md_ollama_start(const char *json);
int md_ollama_poll(MdOllama *op); // 0 pending, 1 complete, -1 failed
const char *md_ollama_reply(MdOllama *op);
void md_ollama_close(MdOllama *op);
