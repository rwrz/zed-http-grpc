; Embed real grammars inside request bodies so JSON/XML get proper
; highlighting and structure instead of being treated as opaque blobs.

((json_body) @injection.content
  (#set! injection.language "json"))

((xml_body) @injection.content
  (#set! injection.language "xml"))

((graphql_body) @injection.content
  (#set! injection.language "graphql"))
