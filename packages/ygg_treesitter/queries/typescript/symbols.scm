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

; Functions assigned to properties, the CommonJS/prototype style. The value
; may be one link of a chained assignment (`res.a = res.b = function …`).
; `obj.name = …` and `a.b.name = …` belong to the object: method, scope `obj`
; (`b`); `this.name = …` is not a definition.
(assignment_expression
  left: (member_expression
    object: (identifier) @definition.scope
    property: (property_identifier) @definition.name)
  right: [
    (arrow_function) (function_expression) (generator_function)
    (assignment_expression
      right: [(arrow_function) (function_expression) (generator_function)])]
  (#not-any-of? @definition.scope "exports" "module")) @definition.method
(assignment_expression
  left: (member_expression
    object: (member_expression property: (_) @_property) @definition.scope
    property: (property_identifier) @definition.name)
  right: [
    (arrow_function) (function_expression) (generator_function)
    (assignment_expression
      right: [(arrow_function) (function_expression) (generator_function)])]
  (#not-eq? @_property "prototype")
  (#not-eq? @definition.scope "module.exports")) @definition.method
; `Foo.prototype.name = …`: method of `Foo`.
(assignment_expression
  left: (member_expression
    object: (member_expression
      object: (_) @definition.scope
      property: (property_identifier) @_prototype)
    property: (property_identifier) @definition.name)
  right: [
    (arrow_function) (function_expression) (generator_function)
    (assignment_expression
      right: [(arrow_function) (function_expression) (generator_function)])]
  (#eq? @_prototype "prototype")) @definition.method
; `exports.name = …`, `module.exports.name = …`: module-level functions.
(assignment_expression
  left: (member_expression
    object: [(identifier) (member_expression)] @_exports
    property: (property_identifier) @definition.name)
  right: [
    (arrow_function) (function_expression) (generator_function)
    (assignment_expression
      right: [(arrow_function) (function_expression) (generator_function)])]
  (#any-of? @_exports "exports" "module.exports")) @definition.function
; `module.exports = function name() {}`: named after the function itself.
(assignment_expression
  left: (member_expression) @_exports
  right: [
    (function_expression name: (identifier) @definition.name)
    (generator_function name: (identifier) @definition.name)]
  (#eq? @_exports "module.exports")) @definition.function

; Wrappers that belong to the definition: `export`, `declare`, and the
; `const`/`let` statement around a single declarator.
(export_statement declaration: (_ name: (_) @definition.name)) @definition.extent
(export_statement
  declaration: (lexical_declaration (variable_declarator name: (_) @definition.name))) @definition.extent
(ambient_declaration (_ name: (_) @definition.name)) @definition.extent
(lexical_declaration . (variable_declarator name: (_) @definition.name) .) @definition.extent
(variable_declaration . (variable_declarator name: (_) @definition.name) .) @definition.extent

; The statement around a function assigned to a property (also as one link
; of a chained assignment) or to `module.exports`.
(expression_statement
  (assignment_expression
    left: (member_expression property: (_) @definition.name)
    right: [
      (arrow_function) (function_expression) (generator_function)
      (assignment_expression
        right: [(arrow_function) (function_expression) (generator_function)])])) @definition.extent
(expression_statement
  (assignment_expression
    right: (assignment_expression
      left: (member_expression property: (_) @definition.name)
      right: [(arrow_function) (function_expression) (generator_function)]))) @definition.extent
(expression_statement
  (assignment_expression
    right: [
      (function_expression name: (_) @definition.name)
      (generator_function name: (_) @definition.name)
      (assignment_expression
        right: [
          (function_expression name: (_) @definition.name)
          (generator_function name: (_) @definition.name)])])) @definition.extent

; Calls: `f()`, `x.f()`, `x?.f()`, `f<T>()`, `new F()`, `new x.F()`.
(call_expression function: (identifier) @call.name)
(call_expression
  function: (member_expression object: (_) @call.receiver property: (_) @call.name))
(new_expression constructor: (identifier) @call.name)
(new_expression
  constructor: (member_expression object: (_) @call.receiver property: (_) @call.name))
