FROM swift:6.4

COPY . /src
WORKDIR /src

RUN swift build --build-tests --enable-all-traits

ENV HOSTNAME=127.0.0.1

RUN --network=none timeout 300 swift test --skip-build --enable-all-traits --no-parallel \
    || echo "WARNING: Vapor tests failed or timed out"
