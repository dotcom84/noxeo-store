FROM python:3.13-slim
COPY requirements.txt /app/
RUN pip install --no-cache-dir -r /app/requirements.txt \
    && useradd --uid 10001 --no-create-home repo && install -d -o repo /data
COPY macrepo.py /app/
USER repo
ENV MACREPO_DATA=/data PYTHONUNBUFFERED=1
VOLUME /data
EXPOSE 8080
HEALTHCHECK CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=3)"]
ENTRYPOINT ["python", "/app/macrepo.py"]
CMD ["serve"]
