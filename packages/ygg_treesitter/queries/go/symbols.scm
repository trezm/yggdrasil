; Definitions and calls of Go. Capture convention: see README.md.

; Leading lines: comments (doc comments) above a definition.
(comment) @leading

; The blank identifier `_` defines nothing: `func _()`, `var _ I = (*T)(nil)`.
((function_declaration name: (identifier) @definition.name) @definition.function
  (#not-eq? @definition.name "_"))

; Methods are declared outside their type: the receiver type is the scope.
((method_declaration
  receiver: (parameter_list (parameter_declaration type: (_) @definition.scope))
  name: (field_identifier) @definition.name) @definition.method
  (#not-eq? @definition.name "_"))

(type_spec name: (type_identifier) @definition.name) @definition.type
(type_spec name: (type_identifier) @definition.name type: (interface_type)) @definition.interface
(type_alias name: (type_identifier) @definition.name) @definition.type_alias
; `type X struct {…}` includes the `type` keyword (ungrouped declarations).
(type_declaration . [(type_spec name: (type_identifier) @definition.name) (type_alias name: (type_identifier) @definition.name)] .) @definition.extent

; Interface methods (become methods of the interface) and struct fields.
(method_elem name: (field_identifier) @definition.name) @definition.function
((field_declaration name: (field_identifier) @definition.name) @definition.field
  (#not-eq? @definition.name "_"))

; Package-level constants and variables.
((source_file (const_declaration (const_spec name: (identifier) @definition.name) @definition.constant))
  (#not-eq? @definition.name "_"))
((source_file (var_declaration (var_spec name: (identifier) @definition.name) @definition.variable))
  (#not-eq? @definition.name "_"))
((source_file (var_declaration (var_spec_list (var_spec name: (identifier) @definition.name) @definition.variable)))
  (#not-eq? @definition.name "_"))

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

; Supertypes: embedded struct fields and embedded interfaces.
(type_spec
  name: (type_identifier) @definition.name
  type: (struct_type
    (field_declaration_list (field_declaration !name type: (_) @definition.supertype))))
(type_spec
  name: (type_identifier) @definition.name
  type: (interface_type
    (type_elem . [(type_identifier) (qualified_type)] @definition.supertype .)))

; Bindings: parameters and receivers, `:=`, `var`, `const`, range variables
; and type-switch aliases.
(parameter_declaration name: (identifier) @binding.name type: (_) @binding.type)
(variadic_parameter_declaration name: (identifier) @binding.name type: (_) @binding.type)
(short_var_declaration left: (expression_list (identifier) @binding.name))
((var_spec name: (identifier) @binding.name) (#not-eq? @binding.name "_"))
((var_spec name: (identifier) @binding.name type: (_) @binding.type) (#not-eq? @binding.name "_"))
(const_spec name: (identifier) @binding.name)
(range_clause left: (expression_list (identifier) @binding.name))
(type_switch_statement alias: (expression_list (identifier) @binding.name))

; Types evident from a single initialiser: `Foo{}`, `&Foo{}`, `new(Foo)`,
; `NewFoo(…)`, `pkg.NewFoo(…)` (`@binding.type.factory` drops the `New` and
; keeps the package: `pkg.Foo`).
(short_var_declaration
  left: (expression_list . (identifier) @binding.name .)
  right: (expression_list .
    [
      (composite_literal type: [(type_identifier) (qualified_type) (generic_type)] @binding.type)
      (unary_expression
        operand: (composite_literal type: [(type_identifier) (qualified_type) (generic_type)] @binding.type))
    ] .))
(var_spec
  name: (identifier) @binding.name
  !type
  value: (expression_list .
    [
      (composite_literal type: [(type_identifier) (qualified_type) (generic_type)] @binding.type)
      (unary_expression
        operand: (composite_literal type: [(type_identifier) (qualified_type) (generic_type)] @binding.type))
    ] .))
((short_var_declaration
  left: (expression_list . (identifier) @binding.name .)
  right: (expression_list .
    (call_expression
      function: (identifier) @_new
      arguments: (argument_list . (_) @binding.type .)) .))
  (#eq? @_new "new"))
((var_spec
  name: (identifier) @binding.name
  !type
  value: (expression_list .
    (call_expression
      function: (identifier) @_new
      arguments: (argument_list . (_) @binding.type .)) .))
  (#eq? @_new "new"))
((short_var_declaration
  left: (expression_list . (identifier) @binding.name .)
  right: (expression_list .
    (call_expression
      function: [
        (identifier) @binding.type.factory @_factory
        (selector_expression field: (field_identifier) @_factory) @binding.type.factory]) .))
  (#match? @_factory "^New[A-Z]"))
((var_spec
  name: (identifier) @binding.name
  !type
  value: (expression_list .
    (call_expression
      function: [
        (identifier) @binding.type.factory @_factory
        (selector_expression field: (field_identifier) @_factory) @binding.type.factory]) .))
  (#match? @_factory "^New[A-Z]"))

; Type parameters, with the declaration that declares them; a method's
; receiver `Box[T]` declares `T` for the method.
(_
  type_parameters: (type_parameter_list
    (type_parameter_declaration name: (identifier) @type_parameter.name))) @type_parameter.owner
(method_declaration
  receiver: (parameter_list
    (parameter_declaration
      type: [
        (generic_type type_arguments: (type_arguments (type_elem (type_identifier) @type_parameter.name)))
        (pointer_type
          (generic_type type_arguments: (type_arguments (type_elem (type_identifier) @type_parameter.name))))]))) @type_parameter.owner

; The package clause, and imports: named, dot (wildcard) and plain ones,
; whose name derives from the path; `import _ "x"` binds nothing.
(package_clause (package_identifier) @package)
(import_spec name: (package_identifier) @import.name path: (_) @import.source)
(import_spec name: (dot) @import.wildcard path: (_) @import.source)
(import_spec !name path: (_) @import.source)
