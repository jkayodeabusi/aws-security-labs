FROM public.ecr.aws/docker/library/python:3.13-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py policy.json ./
RUN useradd -u 10001 app
USER 10001
EXPOSE 8080
CMD ["waitress-serve", "--listen=0.0.0.0:8080", "--threads=12", "app:app"]
