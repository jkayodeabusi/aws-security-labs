FROM public.ecr.aws/docker/library/python:3.13-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py page.html ./
RUN useradd -u 10001 app
USER 10001
EXPOSE 8080
# opentelemetry-instrument adds tracing to Flask, boto3 and urllib without a change in app.py
# waitress, not gunicorn: gunicorn forks a worker, and the thread that reads the X-Ray sampling rules is lost in the fork
CMD ["opentelemetry-instrument", "waitress-serve", "--listen=0.0.0.0:8080", "--threads=8", "app:app"]
