# llama.cpp behind the two paths SageMaker calls: GET /ping and POST /invocations.
FROM ghcr.io/ggml-org/llama.cpp:server
USER root
RUN apt-get update && apt-get install -y --no-install-recommends python3 && rm -rf /var/lib/apt/lists/*
COPY serve.py /opt/serve.py
ENTRYPOINT ["python3", "/opt/serve.py"]
