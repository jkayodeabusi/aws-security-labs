ARG BASE
FROM ${BASE}
RUN pip install --no-cache-dir "boto3==1.*"
COPY app.py /srv/app.py
USER 1000
EXPOSE 8000
CMD ["python", "/srv/app.py"]
