# Builds MongoDB's SearchaaS MCP server from a pinned upstream commit.
# AgentCore requires linux/arm64 and the server must listen on :8000/mcp.
ARG AI_SEARCH_REF=ceaa1135cb20622ea1235a40cbf66bc94515692d

FROM python:3.11-slim AS build
ARG AI_SEARCH_REF
WORKDIR /src
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential git curl \
    && rm -rf /var/lib/apt/lists/* \
    && git init \
    && git remote add origin https://github.com/mongodb/mongodb-ai-search.git \
    && git fetch --depth=1 origin "$AI_SEARCH_REF" \
    && git checkout --detach FETCH_HEAD
RUN pip install --upgrade pip \
    && pip install --prefix=/install --no-cache-dir --no-warn-script-location -r requirements.txt

FROM python:3.11-slim AS runtime
ARG AI_SEARCH_REF
RUN apt-get update && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --uid 1000 --shell /bin/false appuser
COPY --from=build /install /usr/local
COPY --from=build /src/searchaas /app/searchaas
COPY services/mongodb-ai-search/entrypoint.py /app/entrypoint.py
COPY services/mongodb-ai-search/searchaas-ask-source.yaml /app/searchaas-ask-source.yaml
WORKDIR /app
ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONPATH=/app \
    HOME=/home/appuser \
    SEARCHAAS_CONFIG=/app/searchaas-ask-source.yaml \
    MCP_HOST=0.0.0.0 \
    MCP_PORT=8000 \
    MCP_TRANSPORT=streamable-http \
    AI_SEARCH_UPSTREAM_REF=${AI_SEARCH_REF}
EXPOSE 8000
USER appuser
ENTRYPOINT ["python", "/app/entrypoint.py"]
