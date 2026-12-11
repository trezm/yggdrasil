; Definitions and calls of TypeScript and TSX. Capture convention: see
; README.md.

; Leading lines: comments (JSDoc included) and decorators above a definition.
[(comment) (decorator)] @leading

; Top-level bindings: variables, `const` ones constants. The function,
; class and call patterns below override the kind.
(program (lexical_declaration (variable_declarator name: (identifier) @definition.name) @definition.variable))
(program (variable_declaration (variable_declarator name: (identifier) @definition.name) @definition.variable))
(program
  (lexical_declaration kind: "const" (variable_declarator name: (identifier) @definition.name) @definition.constant))
(program
  (export_statement
    declaration: (lexical_declaration (variable_declarator name: (identifier) @definition.name) @definition.variable)))
(program
  (export_statement
    declaration: (lexical_declaration
      kind: "const" (variable_declarator name: (identifier) @definition.name) @definition.constant)))

; Functions. Functions directly inside a class or interface become methods.
(function_declaration name: (identifier) @definition.name) @definition.function
(generator_function_declaration name: (identifier) @definition.name) @definition.function
(function_signature name: (identifier) @definition.name) @definition.function
(method_definition name: (_) @definition.name) @definition.function
; Signatures in interfaces and classes (overloads), not in type literals.
(interface_body (method_signature name: (_) @definition.name) @definition.function)
(class_body (method_signature name: (_) @definition.name) @definition.function)
; Overload signatures: a same-named implementation directly below absorbs
; them (`@definition.overload`, see README.md); without one they stay.
(function_signature name: (identifier) @definition.name) @definition.overload
(class_body (method_signature name: (_) @definition.name) @definition.overload)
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
(interface_body (property_signature name: (_) @definition.name) @definition.field)
(public_field_definition
  name: (_) @definition.name
  value: [(arrow_function) (function_expression) (generator_function)]) @definition.function

; `const X = wrap(…, () => {…})`: a function built by a call (`memo`,
; `$constructor`, `asyncHandler`), also one call deeper (`memo(forwardRef(…))`).
(variable_declarator
  name: (identifier) @definition.name
  value: (call_expression arguments: (arguments [(arrow_function) (function_expression) (generator_function)]))) @definition.function
(variable_declarator
  name: (identifier) @definition.name
  value: (call_expression
    arguments: (arguments (call_expression arguments: (arguments [(arrow_function) (function_expression) (generator_function)]))))) @definition.function

; Named function expressions that no binding names: call arguments (`defineGetter(req, "q", function query() {})`), return values, array elements.
(arguments (function_expression name: (identifier) @definition.name) @definition.function)
(arguments (generator_function name: (identifier) @definition.name) @definition.function)
(return_statement (function_expression name: (identifier) @definition.name) @definition.function)
(array (function_expression name: (identifier) @definition.name) @definition.function)

; `export default function () {}` / `export default class {}`: named `default`.
(export_statement
  "default" @definition.name
  value: [(function_expression !name) (generator_function !name) (arrow_function)]) @definition.function
(export_statement "default" @definition.name value: (class !name)) @definition.type

; Test suites and cases at statement level: `describe("name", () => {…})` is
; a module named by the string (its cases get it as scope), `it("name", …)` a
; function, hooks functions named after the hook. Also `describe.skip(…)`,
; `it.only(…)` and `test.each(…)(…)`. `@definition.test` joins their
; qualified names with ` › `; the framework call itself is not a call
; (`@call.excluded`), the calls inside the callback are.
((expression_statement
  (call_expression
    function: [
      (identifier) @_test @call.excluded
      (member_expression object: (identifier) @_test property: (_) @call.excluded)
      (call_expression
        function: (member_expression object: (identifier) @_test property: (_) @call.excluded))]
    arguments: (arguments . [(string) (template_string)] @definition.name [(arrow_function) (function_expression) (generator_function)])) @definition.test)
  (#any-of? @_test "describe" "context" "suite" "fdescribe" "xdescribe" "xcontext")) @definition.module
((expression_statement
  (call_expression
    function: [
      (identifier) @_test @call.excluded
      (member_expression object: (identifier) @_test property: (_) @call.excluded)
      (call_expression
        function: (member_expression object: (identifier) @_test property: (_) @call.excluded))]
    arguments: (arguments . [(string) (template_string)] @definition.name [(arrow_function) (function_expression) (generator_function)])) @definition.test)
  (#any-of? @_test "it" "test" "specify" "bench" "fit" "xit" "xtest")) @definition.function
((expression_statement
  (call_expression
    function: (identifier) @definition.name @call.excluded
    arguments: (arguments . [(arrow_function) (function_expression) (generator_function)])) @definition.test)
  (#any-of? @definition.name "beforeEach" "afterEach" "beforeAll" "afterAll" "before" "after")) @definition.function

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

; Members of an object literal bound to a name take that name as scope:
; `const o = { m() {} }` → `o.m`, `x.y = { … }` → `y.m`, a nested
; `key: { m() {} }` → `key.m`. Objects not bound to a name (arguments,
; return values) leave their members without scope.
(variable_declarator
  name: (identifier) @definition.scope
  value: (object [
    (method_definition name: (_) @definition.name)
    (pair key: (_) @definition.name value: [(arrow_function) (function_expression) (generator_function)])]))
((assignment_expression
  left: [(identifier) (member_expression)] @definition.scope
  right: (object [
    (method_definition name: (_) @definition.name)
    (pair key: (_) @definition.name value: [(arrow_function) (function_expression) (generator_function)])]))
  (#not-any-of? @definition.scope "exports" "module.exports"))
(pair
  key: (_) @definition.scope
  value: (object [
    (method_definition name: (_) @definition.name)
    (pair key: (_) @definition.name value: [(arrow_function) (function_expression) (generator_function)])]))
; `module.exports = { foo() {}, bar: function () {} }`: module-level functions.
((assignment_expression
  left: [(identifier) (member_expression)] @_exports
  right: (object [
    (method_definition name: (_) @definition.name) @definition.function @definition.exported
    (pair key: (_) @definition.name value: [(arrow_function) (function_expression) (generator_function)]) @definition.function @definition.exported]))
  (#any-of? @_exports "exports" "module.exports"))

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
  (#any-of? @_exports "exports" "module.exports")) @definition.function @definition.exported
; `module.exports = function name() {}`: named after the function itself.
(assignment_expression
  left: (member_expression) @_exports
  right: [
    (function_expression name: (identifier) @definition.name)
    (generator_function name: (identifier) @definition.name)]
  (#eq? @_exports "module.exports")) @definition.function @definition.exported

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

; Supertypes: `extends` and `implements` of classes, `extends` of interfaces.
(class_declaration
  name: (type_identifier) @definition.name
  (class_heritage (extends_clause value: (_) @definition.supertype)))
(class_declaration
  name: (type_identifier) @definition.name
  (class_heritage (implements_clause (_) @definition.supertype)))
(abstract_class_declaration
  name: (type_identifier) @definition.name
  (class_heritage (extends_clause value: (_) @definition.supertype)))
(abstract_class_declaration
  name: (type_identifier) @definition.name
  (class_heritage (implements_clause (_) @definition.supertype)))
(interface_declaration
  name: (type_identifier) @definition.name
  (extends_type_clause type: (_) @definition.supertype))

; Bindings: parameters, declarators, destructuring, loop and catch variables.
(arrow_function parameter: (identifier) @binding.name)
(assignment_pattern left: (identifier) @binding.name)
(rest_pattern (identifier) @binding.name)
(object_pattern (shorthand_property_identifier_pattern) @binding.name)
(object_assignment_pattern left: (shorthand_property_identifier_pattern) @binding.name)
(pair_pattern value: (identifier) @binding.name)
(array_pattern (identifier) @binding.name)
(variable_declarator name: (identifier) @binding.name)
(for_in_statement left: (identifier) @binding.name)
(catch_clause parameter: (identifier) @binding.name)
(required_parameter pattern: (identifier) @binding.name)
(required_parameter pattern: (identifier) @binding.name type: (type_annotation) @binding.type)
(optional_parameter pattern: (identifier) @binding.name)
(optional_parameter pattern: (identifier) @binding.name type: (type_annotation) @binding.type)
(variable_declarator name: (identifier) @binding.name type: (type_annotation) @binding.type)

; `new Foo(…)` and `new m.Foo(…)` (as `m.Foo`) name the type of an untyped declarator.
(variable_declarator
  name: (identifier) @binding.name
  !type
  value: (new_expression constructor: [(identifier) (member_expression)] @binding.type))

; Type parameters, with the declaration that declares them.
(_
  type_parameters: (type_parameters (type_parameter name: (type_identifier) @type_parameter.name))) @type_parameter.owner

; Imports: ES modules and CommonJS `require`.
(import_statement
  (import_clause
    (named_imports (import_specifier name: (_) @import.name @import.original !alias)))
  source: (string (string_fragment) @import.source))
(import_statement
  (import_clause
    (named_imports (import_specifier name: (_) @import.original alias: (_) @import.name)))
  source: (string (string_fragment) @import.source))
(import_statement
  (import_clause (identifier) @import.name.default)
  source: (string (string_fragment) @import.source))
(import_statement
  (import_clause (namespace_import (identifier) @import.name))
  source: (string (string_fragment) @import.source))
((variable_declarator
  name: (identifier) @import.name
  value: (call_expression
    function: (identifier) @_require
    arguments: (arguments . (string (string_fragment) @import.source) .)))
  (#eq? @_require "require"))
; `const a = require('./m').b`: the member `b` of the module.
((variable_declarator
  name: (identifier) @import.name
  value: (member_expression
    object: (call_expression
      function: (identifier) @_require
      arguments: (arguments . (string (string_fragment) @import.source) .))
    property: (property_identifier) @import.original))
  (#eq? @_require "require"))
((variable_declarator
  name: (object_pattern (shorthand_property_identifier_pattern) @import.name @import.original)
  value: (call_expression
    function: (identifier) @_require
    arguments: (arguments . (string (string_fragment) @import.source) .)))
  (#eq? @_require "require"))
((variable_declarator
  name: (object_pattern (pair_pattern key: (_) @import.original value: (identifier) @import.name))
  value: (call_expression
    function: (identifier) @_require
    arguments: (arguments . (string (string_fragment) @import.source) .)))
  (#eq? @_require "require"))
(import_require_clause (identifier) @import.name source: (string (string_fragment) @import.source))

; Module files and what they export (`SymbolDef.isPrivate`, README.md): a
; file with an import, export, `require(…)`, `module.exports` or `exports.x`
; is a module; `@definition.exported` marks a definition exported by its own
; declaration, `@export.name` a top-level name exported elsewhere.
(import_statement) @module
(export_statement) @module
((call_expression function: (identifier) @_require) @module
  (#eq? @_require "require"))
((member_expression object: (identifier) @_module property: (property_identifier) @_exports) @module
  (#eq? @_module "module")
  (#eq? @_exports "exports"))
((member_expression object: (identifier) @_exports) @module
  (#eq? @_exports "exports"))
(export_statement declaration: (_ name: (_) @definition.name)) @definition.exported
(export_statement
  declaration: [
    (lexical_declaration (variable_declarator name: (_) @definition.name))
    (variable_declaration (variable_declarator name: (_) @definition.name))]) @definition.exported
(export_statement "default" @definition.name) @definition.exported
(export_statement value: (identifier) @export.name)
(export_statement !source (export_clause (export_specifier name: (_) @export.name)))
((assignment_expression
  left: (member_expression) @_exports
  right: (identifier) @export.name)
  (#eq? @_exports "module.exports"))
((assignment_expression
  left: (member_expression object: [(identifier) (member_expression)] @_exports)
  right: (identifier) @export.name)
  (#any-of? @_exports "exports" "module.exports"))
((assignment_expression
  left: [(identifier) (member_expression)] @_exports
  right: (object [
    (shorthand_property_identifier) @export.name
    (pair value: (identifier) @export.name)]))
  (#any-of? @_exports "exports" "module.exports"))
