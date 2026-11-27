FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py grounding.py scope.py ./
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
EXPOSE 8080
RUN useradd --create-home --uid 1000 --shell /bin/false appuser
USER appuser
CMD ["python", "app.py"]
