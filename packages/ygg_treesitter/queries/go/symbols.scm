; Definitions and calls of Go. Capture convention: see README.md.

; Leading lines: comments (doc comments) above a definition.
(comment) @leading

(function_declaration name: (identifier) @definition.name) @definition.function

; Methods are declared outside their type: the receiver type is the scope.
(method_declaration
  receiver: (parameter_list (parameter_declaration type: (_) @definition.scope))
  name: (field_identifier) @definition.name) @definition.method

(type_spec name: (type_identifier) @definition.name) @definition.type
(type_spec name: (type_identifier) @definition.name type: (interface_type)) @definition.interface
(type_alias name: (type_identifier) @definition.name) @definition.type_alias
; `type X struct {…}` includes the `type` keyword (ungrouped declarations).
(type_declaration . [(type_spec name: (type_identifier) @definition.name) (type_alias name: (type_identifier) @definition.name)] .) @definition.extent

; Interface methods (become methods of the interface) and struct fields.
(method_elem name: (field_identifier) @definition.name) @definition.function
(field_declaration name: (field_identifier) @definition.name) @definition.field

; Package-level constants and variables.
(source_file (const_declaration (const_spec name: (identifier) @definition.name) @definition.constant))
(source_file (var_declaration (var_spec name: (identifier) @definition.name) @definition.variable))
(source_file (var_declaration (var_spec_list (var_spec name: (identifier) @definition.name) @definition.variable)))

; Calls: `f()`, `x.f()`, and generic instantiations `f[T]()`, `x.F[T]()`
; (which the grammar parses as index or conversion expressions).
(call_expression function: (identifier) @call.name)
(call_expression
  function: (selector_expression operand: (_) @call.receiver field: (field_identifier) @call.name))
(call_expression function: (index_expression operand: (identifier) @call.name))
(call_expression
  function: (index_expression
    operand: (selector_expression operand: (_) @call.receiver field: (field_identifier) @call.name)))
(type_conversion_expression type: (generic_type type: (type_identifier) @call.name))
(type_conversion_expression
  type: (generic_type type: (qualified_type package: (_) @call.receiver name: (type_identifier) @call.name)))
