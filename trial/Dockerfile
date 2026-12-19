FROM node:24-slim AS build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci
COPY site/ site/
COPY tsconfig.json ./
ARG SAYIT_SITE_ORIGIN=http://localhost:8000
ARG SAYIT_SOURCE_REVISION
RUN npm run build:site

FROM python:3.12-slim
WORKDIR /srv
COPY trial/requirements.txt trial/
RUN pip install --no-cache-dir -r trial/requirements.txt && useradd -m -u 10240 sayit && mkdir runtime && chown sayit runtime
COPY trial/ trial/
COPY --from=build /src/site/dist/ site/dist/
COPY LICENSE ./
ENV SAYIT_BIND=0.0.0.0 PYTHONDONTWRITEBYTECODE=1
USER sayit
CMD ["python", "-m", "trial"]
