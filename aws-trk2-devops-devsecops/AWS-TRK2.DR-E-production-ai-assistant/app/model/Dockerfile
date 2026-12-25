# llama.cpp with three open models inside: a large one, a small one, and one that turns text into numbers
FROM ghcr.io/ggml-org/llama.cpp:server
ADD --chmod=644 https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf /large.gguf
ADD --chmod=644 https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q8_0.gguf /small.gguf
ADD --chmod=644 https://huggingface.co/second-state/All-MiniLM-L6-v2-Embedding-GGUF/resolve/main/all-MiniLM-L6-v2-Q8_0.gguf /embed.gguf
ENTRYPOINT ["/app/llama-server", "--host", "127.0.0.1"]
