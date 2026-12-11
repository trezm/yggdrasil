; Definitions and calls of Python. Capture convention: see README.md.

; Leading lines: comments above a definition (decorators are part of the
; decorated_definition extent below).
(comment) @leading

; Functions. Functions directly inside a class become methods.
(function_definition name: (identifier) @definition.name) @definition.function
((function_definition name: (identifier) @definition.name) @definition.constructor
  (#eq? @definition.name "__init__"))

(class_definition name: (identifier) @definition.name) @definition.type

; Decorators belong to the definition they decorate.
(decorated_definition
  definition: (_ name: (identifier) @definition.name)) @definition.extent

; Module-level assignments are variables; ALL_CAPS ones constants.
(module
  (expression_statement
    (assignment left: (identifier) @definition.name) @definition.variable))
; Module-level ALL_CAPS assignments are constants.
(module
  (expression_statement
    (assignment left: (identifier) @definition.name) @definition.constant)
  (#match? @definition.name "^[A-Z][A-Z0-9_]*$"))

; Class-level assignments are fields.
(class_definition
  body: (block
    (expression_statement
      (assignment left: (identifier) @definition.name) @definition.field)))

; Lambdas bound to a name are functions (after the patterns above, which
; they override: when several patterns capture the same name node, the last
; one decides the kind).
(assignment
  left: (identifier) @definition.name
  right: (lambda)) @definition.function

; Calls: `f()` and `x.f()`.
(call function: (identifier) @call.name)
(call function: (attribute object: (_) @call.receiver attribute: (identifier) @call.name))

; Supertypes: base classes, not keyword arguments such as `metaclass=`.
(class_definition
  name: (identifier) @definition.name
  superclasses: (argument_list
    [(identifier) (attribute) (subscript)] @definition.supertype))

; Bindings: parameters (not `self`/`cls`), assignments, loop, `with`/`except`
; targets and walrus names.
((parameters (identifier) @binding.name)
  (#not-any-of? @binding.name "self" "cls"))
(lambda_parameters (identifier) @binding.name)
(typed_parameter (identifier) @binding.name type: (type) @binding.type)
(default_parameter name: (identifier) @binding.name)
(typed_default_parameter name: (identifier) @binding.name type: (type) @binding.type)
(list_splat_pattern (identifier) @binding.name)
(dictionary_splat_pattern (identifier) @binding.name)
(assignment left: (identifier) @binding.name)
(assignment left: (identifier) @binding.name type: (type) @binding.type)
(pattern_list (identifier) @binding.name)
(tuple_pattern (identifier) @binding.name)
(for_statement left: (identifier) @binding.name)
(for_in_clause left: (identifier) @binding.name)
(as_pattern_target (identifier) @binding.name)
(named_expression name: (identifier) @binding.name)

; `x = Foo(…)`, `x = mod.Foo(…)`: an upper-case callee names the type
; (`mod.Foo`, qualifier kept).
(assignment
  left: (identifier) @binding.name
  !type
  right: (call
    function: [
      (identifier) @binding.type @_class
      (attribute attribute: (identifier) @_class) @binding.type])
  (#match? @_class "^[A-Z]"))

; PEP 695 type parameters, with the definition that declares them.
(function_definition
  type_parameters: (type_parameter (type (identifier) @type_parameter.name))) @type_parameter.owner
(class_definition
  type_parameters: (type_parameter (type (identifier) @type_parameter.name))) @type_parameter.owner

; Imports. `import a.b` binds `a`; `import a.b as m` binds `m` to `a.b`;
; `from m import f [as g]` binds members; `from m import *` is a wildcard.
(import_statement name: (dotted_name . (identifier) @import.name @import.source))
(import_statement name: (aliased_import name: (dotted_name) @import.source alias: (identifier) @import.name))
(import_from_statement
  module_name: (_) @import.source
  name: (dotted_name . (identifier) @import.name @import.original .))
(import_from_statement
  module_name: (_) @import.source
  name: (aliased_import name: (dotted_name) @import.original alias: (identifier) @import.name))
(import_from_statement module_name: (_) @import.source (wildcard_import) @import.wildcard)
