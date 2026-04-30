; Each request gets a "Run" gutter button anchored on the method token.
; Captures named in UPPER_CASE (no leading underscore) become $ZED_CUSTOM_*
; environment variables exposed to the bound task in tasks.json.

(
  (request
    (method) @run @HTTP_METHOD
    (target_url) @HTTP_URL
  ) @_http-request
  (#set! tag http-request)
)
