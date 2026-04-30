; Each request gets a "Run" gutter button. We tag GRPC and non-GRPC
; differently so the bound task can use the right runner:
;
;   tag http-request → httpyac (covers HTTP, GraphQL, WebSocket)
;   tag grpc-request → grpcurl (gRPC-native, better TLS/proto handling)
;
; Captures named in UPPER_CASE (no leading underscore) become $ZED_CUSTOM_*
; environment variables exposed to the bound task.

; HTTP / WebSocket / GraphQL → httpyac
(
  (request
    (method) @run @HTTP_METHOD
    (target_url) @HTTP_URL
  ) @_http-request
  (#any-of? @HTTP_METHOD
    "GET" "POST" "PUT" "DELETE" "PATCH" "HEAD" "OPTIONS"
    "TRACE" "CONNECT" "LIST" "GRAPHQL" "WEBSOCKET")
  (#set! tag http-request)
)

; gRPC → grpcurl
(
  (request
    (method) @run @GRPC_METHOD
    (target_url) @GRPC_URL
  ) @_grpc-request
  (#eq? @GRPC_METHOD "GRPC")
  (#set! tag grpc-request)
)
