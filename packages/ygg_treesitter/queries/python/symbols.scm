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

; Lambdas bound to a name are functions (after the two patterns above, which
; they override: when several patterns capture the same name node, the last
; one decides the kind).
(assignment
  left: (identifier) @definition.name
  right: (lambda)) @definition.function

; Calls: `f()` and `x.f()`.
(call function: (identifier) @call.name)
(call function: (attribute object: (_) @call.receiver attribute: (identifier) @call.name))
