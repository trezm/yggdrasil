; Definitions and calls of JavaScript. Capture convention: see README.md.

; Leading lines: comments (JSDoc included) and decorators above a definition.
[(comment) (decorator)] @leading

; Functions. Functions directly inside a class become methods.
(function_declaration name: (identifier) @definition.name) @definition.function
(generator_function_declaration name: (identifier) @definition.name) @definition.function
(method_definition name: (_) @definition.name) @definition.function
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
(field_definition property: (_) @definition.name) @definition.field
(field_definition
  property: (_) @definition.name
  value: [(arrow_function) (function_expression) (generator_function)]) @definition.function

; Object-literal methods belong to the object: kind method (no scope).
(object (method_definition name: (_) @definition.name) @definition.method)
(object
  (pair
    key: (_) @definition.name
    value: [(arrow_function) (function_expression) (generator_function)]) @definition.method)

(class_declaration name: (identifier) @definition.name) @definition.type
(variable_declarator name: (identifier) @definition.name value: (class)) @definition.type

; Wrappers that belong to the definition: `export`, and the `const`/`let`
; statement around a single declarator.
(export_statement declaration: (_ name: (_) @definition.name)) @definition.extent
(export_statement
  declaration: (lexical_declaration (variable_declarator name: (_) @definition.name))) @definition.extent
(lexical_declaration . (variable_declarator name: (_) @definition.name) .) @definition.extent
(variable_declaration . (variable_declarator name: (_) @definition.name) .) @definition.extent

; Calls: `f()`, `x.f()`, `x?.f()`, `new F()`, `new x.F()`.
(call_expression function: (identifier) @call.name)
(call_expression
  function: (member_expression object: (_) @call.receiver property: (_) @call.name))
(new_expression constructor: (identifier) @call.name)
(new_expression
  constructor: (member_expression object: (_) @call.receiver property: (_) @call.name))
