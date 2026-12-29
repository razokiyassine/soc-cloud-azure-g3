FROM docker.io/library/python:3.12-slim
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY server.py .
# Run Command staging deliberately uses 0600 on the host. Inside the image,
# application code is non-secret and must be readable by the non-root UID.
RUN chmod 0444 /app/server.py
USER 10001:10001
EXPOSE 8080
CMD ["python", "/app/server.py"]
