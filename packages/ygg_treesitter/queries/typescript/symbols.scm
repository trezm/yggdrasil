; Definitions and calls of TypeScript and TSX. Capture convention: see
; README.md.

; Leading lines: comments (JSDoc included) and decorators above a definition.
[(comment) (decorator)] @leading

; Functions. Functions directly inside a class or interface become methods.
(function_declaration name: (identifier) @definition.name) @definition.function
(generator_function_declaration name: (identifier) @definition.name) @definition.function
(function_signature name: (identifier) @definition.name) @definition.function
(method_definition name: (_) @definition.name) @definition.function
(method_signature name: (_) @definition.name) @definition.function
(abstract_method_signature name: (_) @definition.name) @definition.function
((method_definition name: (_) @definition.name) @definition.constructor
  (#eq? @definition.name "constructor"))

; Callables bound to a name: `const f = () => {}`, `x = function () {}`,
; object-literal `key: () => {}` and class fields holding a function.
(variable_declarator
  name: (identifier) @definition.name
  value: [(arrow_function) (function_expression) (generator_function)]) @definition.function
(pair
  key: (_) @definition.name
  value: [(arrow_function) (function_expression) (generator_function)]) @definition.function
(public_field_definition name: (_) @definition.name) @definition.field
(property_signature name: (_) @definition.name) @definition.field
(public_field_definition
  name: (_) @definition.name
  value: [(arrow_function) (function_expression) (generator_function)]) @definition.function

; Object-literal methods belong to the object: kind method (no scope).
(object (method_definition name: (_) @definition.name) @definition.method)
(object
  (pair
    key: (_) @definition.name
    value: [(arrow_function) (function_expression) (generator_function)]) @definition.method)

(class_declaration name: (type_identifier) @definition.name) @definition.type
(abstract_class_declaration name: (type_identifier) @definition.name) @definition.type
(variable_declarator name: (identifier) @definition.name value: (class)) @definition.type
(enum_declaration name: (identifier) @definition.name) @definition.type
(interface_declaration name: (type_identifier) @definition.name) @definition.interface
(type_alias_declaration name: (type_identifier) @definition.name) @definition.type_alias
(internal_module name: (_) @definition.name) @definition.module
(module name: (_) @definition.name) @definition.module

; Wrappers that belong to the definition: `export`, `declare`, and the
; `const`/`let` statement around a single declarator.
(export_statement declaration: (_ name: (_) @definition.name)) @definition.extent
(export_statement
  declaration: (lexical_declaration (variable_declarator name: (_) @definition.name))) @definition.extent
(ambient_declaration (_ name: (_) @definition.name)) @definition.extent
(lexical_declaration . (variable_declarator name: (_) @definition.name) .) @definition.extent
(variable_declaration . (variable_declarator name: (_) @definition.name) .) @definition.extent

; Calls: `f()`, `x.f()`, `x?.f()`, `f<T>()`, `new F()`, `new x.F()`.
(call_expression function: (identifier) @call.name)
(call_expression
  function: (member_expression object: (_) @call.receiver property: (_) @call.name))
(new_expression constructor: (identifier) @call.name)
(new_expression
  constructor: (member_expression object: (_) @call.receiver property: (_) @call.name))
