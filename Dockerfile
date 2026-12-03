# Imagen de t2s: Dart estático + exiftool.
# El mux de MotionPhoto2 todavía no se usa en runtime (etapa `mux` pendiente).

FROM dart:stable AS build
WORKDIR /app

COPY pubspec.yaml pubspec.lock ./
RUN dart pub get

COPY analysis_options.yaml ./
COPY bin ./bin
COPY lib ./lib
RUN dart pub get --offline \
 && dart compile exe bin/t2s.dart -o /out/t2s

FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      libimage-exiftool-perl \
 && rm -rf /var/lib/apt/lists/*

COPY --from=build /out/t2s /usr/local/bin/t2s

ENTRYPOINT ["t2s"]
CMD ["--help"]
