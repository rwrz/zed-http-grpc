; Methods (GET, POST, GRPC, WEBSOCKET, GRAPHQL, ...)
(method) @function.method

; Comments — both `#` and `###` separators
(comment) @comment

; URLs and their parts
(target_url) @string.special.url
(host) @string.special.url
(path) @string.special.url
(scheme) @keyword
(port) @number

; Headers
(header name: (name) @property)
(header value: (value) @string)

; HTTP status (in expected-response blocks)
(status_code) @constant.numeric
(status_text) @constant
(http_version) @keyword

; Variables — {{name}} and {{$name}}
(variable) @variable
(script_variable) @variable.special

; Variable declarations: @name = value
(variable_declaration name: (identifier) @variable)
(variable_declaration value: (string) @string)
(variable_declaration value: (number) @number)
(variable_declaration value: (boolean) @boolean)

; Bodies
(json_body) @embedded
(xml_body) @embedded
(graphql_body) @embedded
(form_data) @embedded

; External-file body reference: < ./body.json
(external_body) @string.special.path

; httpyac proto directive: proto < ./foo.proto
(proto_directive
  "proto" @keyword
  "<" @operator
  file_path: (path) @string.special.path)

; Query params
(query_param key: (key) @property)
(query_param value: (value) @string)
