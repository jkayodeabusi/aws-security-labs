# llama.cpp's own server image, copied into our registry so the cluster never pulls from outside it.
FROM ghcr.io/ggml-org/llama.cpp:server
USER 1000
EXPOSE 8080
ENTRYPOINT ["/app/llama-server"]
CMD ["-m", "/models/model.gguf", "--host", "0.0.0.0", "--port", "8080", "-c", "2048"]
