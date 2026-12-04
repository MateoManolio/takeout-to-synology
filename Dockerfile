# Imagen de t2s: Dart estático + exiftool.
# El mux de MotionPhoto2 todavía no se usa en runtime (etapa `mux` pendiente).

FROM dart:stable AS build
WORKDIR /app

COPY pubspec.yaml pubspec.lock ./
RUN dart pub get

COPY bin ./bin
COPY lib ./lib

# Ojo: `dart compile exe -o <ruta>` no crea carpetas. Se compila dentro de
# /app (que existe) y desde ahí se copia al runtime.
RUN dart compile exe bin/t2s.dart -o /app/t2s

FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      libimage-exiftool-perl \
 && rm -rf /var/lib/apt/lists/*

COPY --from=build /app/t2s /usr/local/bin/t2s

ENTRYPOINT ["t2s"]
CMD ["--help"]
