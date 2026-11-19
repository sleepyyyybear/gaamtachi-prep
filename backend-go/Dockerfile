FROM golang:1.25 AS build
WORKDIR /src
COPY go.mod go.sum* ./
RUN go mod download || true
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -o /out/advisor ./cmd/advisor
RUN mkdir -p /out/signed

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/advisor /advisor
COPY --from=build --chown=nonroot:nonroot /out/signed /signed
USER nonroot
EXPOSE 8080 9090
ENTRYPOINT ["/advisor"]
CMD ["serve"]
