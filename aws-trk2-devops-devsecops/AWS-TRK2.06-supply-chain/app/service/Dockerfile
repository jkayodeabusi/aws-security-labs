FROM public.ecr.aws/docker/library/python:3.13-alpine
WORKDIR /srv
# The wheels were downloaded from CodeArtifact before this build, so no token ever enters the image.
COPY wheels /wheels
RUN pip install --no-cache-dir --no-index --no-deps /wheels/* && rm -rf /wheels && adduser -D -u 1000 app
COPY app.py .
USER 1000
CMD ["python", "app.py"]
