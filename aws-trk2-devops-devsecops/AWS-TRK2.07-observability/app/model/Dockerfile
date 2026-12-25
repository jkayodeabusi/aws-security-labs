# llama.cpp with an open model inside, so a task starts without a download
FROM ghcr.io/ggml-org/llama.cpp:server
ARG MODEL_URL
ADD --chmod=644 ${MODEL_URL} /model.gguf
EXPOSE 8081
ENTRYPOINT ["/app/llama-server", "-m", "/model.gguf", "--host", "127.0.0.1", "--port", "8081", "-c", "4096", "-np", "2", "-t", "4", "--metrics"]
