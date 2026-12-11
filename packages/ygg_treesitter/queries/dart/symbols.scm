; Definitions and calls of Dart. Capture convention: see README.md.
;
; The grammar represents a function as a signature node followed by a SIBLING
; function_body, and a call as a flat run of siblings: a primary expression,
; then selectors, the last of which holds the argument list.

; Leading lines: comments, doc comments and annotations above a definition.
[(comment) (documentation_comment) (annotation)] @leading

; Functions, getters, setters and operators. Signatures directly inside a
; class, mixin, enum or extension become methods.
(function_signature name: (identifier) @definition.name) @definition.function
(getter_signature name: (identifier) @definition.name) @definition.function
(setter_signature name: (identifier) @definition.name) @definition.function
(operator_signature (binary_operator) @definition.name) @definition.function

; Constructors are named after their last identifier: `Foo` for `Foo()`,
; `named` for `Foo.named()`.
(constructor_signature name: (identifier) @definition.name . (formal_parameter_list)) @definition.constructor
(constant_constructor_signature name: (identifier) @definition.name . (formal_parameter_list)) @definition.constructor
(factory_constructor_signature (identifier) @definition.name . (formal_parameter_list)) @definition.constructor
(redirecting_factory_constructor_signature (identifier) @definition.name . (formal_parameter_list)) @definition.constructor

; The body is the sibling after the signature.
((function_signature name: (identifier) @definition.name) . (function_body) @definition.extent)
((getter_signature name: (identifier) @definition.name) . (function_body) @definition.extent)
((setter_signature name: (identifier) @definition.name) . (function_body) @definition.extent)
((method_signature (_ name: (identifier) @definition.name)) @definition.extent . (function_body) @definition.extent)
((method_signature (operator_signature (binary_operator) @definition.name)) @definition.extent . (function_body) @definition.extent)
((method_signature (factory_constructor_signature (identifier) @definition.name . (formal_parameter_list))) @definition.extent . (function_body) @definition.extent)
; Bodiless members (abstract methods, constructors with initializers or
; redirections) are wrapped in a declaration.
(declaration (_ name: (identifier) @definition.name)) @definition.extent
(declaration (redirecting_factory_constructor_signature (identifier) @definition.name . (formal_parameter_list))) @definition.extent
; Local functions.
(local_function_declaration (lambda_expression parameters: (function_signature name: (identifier) @definition.name))) @definition.extent
; Closures bound to a name: `final f = (x) => x;`.
(initialized_variable_definition name: (identifier) @definition.name value: (function_expression)) @definition.function

(class_definition name: (identifier) @definition.name) @definition.type
(class_definition (interface) name: (identifier) @definition.name) @definition.interface
(mixin_declaration (mixin) . (identifier) @definition.name) @definition.type
(enum_declaration name: (identifier) @definition.name) @definition.type
(extension_type_declaration name: (identifier) @definition.name) @definition.type
; `extension E on Foo` attaches members to Foo; the extension name qualifies.
(extension_declaration
  name: (identifier)? @definition.qualifier
  class: (type_identifier) @definition.name.type) @definition.impl
(type_alias . (type_identifier) @definition.name "=") @definition.type_alias
(type_alias (type_identifier) @definition.name . (formal_parameter_list)) @definition.type_alias

; Fields and top-level constants and variables.
(class_body
  (declaration
    [(initialized_identifier_list (initialized_identifier (identifier) @definition.name))
     (static_final_declaration_list (static_final_declaration (identifier) @definition.name))]) @definition.field)
(program (static_final_declaration_list (static_final_declaration (identifier) @definition.name) @definition.constant))
(program (initialized_identifier_list (initialized_identifier (identifier) @definition.name) @definition.variable))

; Calls. `f()`: an identifier directly followed by an argument selector.
((identifier) @call.name . (selector (argument_part)))
; `a.b.f()`: the receiver is everything from the primary expression to the
; selector before the name.
([(identifier) (this) (parenthesized_expression) (string_literal) (list_literal)
   (set_or_map_literal) (new_expression) (const_object_expression)] @call.receiver
  .
  (selector)* @call.receiver
  .
  (selector [(unconditional_assignable_selector (identifier) @call.name)
             (conditional_assignable_selector (identifier) @call.name)])
  .
  (selector (argument_part)))
; `super.f()`.
((super) @call.receiver
  .
  (unconditional_assignable_selector (identifier) @call.name)
  .
  (selector (argument_part)))
; Cascades: `x..f()`.
([(identifier) (this) (parenthesized_expression)] @call.receiver
  .
  (selector)* @call.receiver
  (cascade_section (cascade_selector (identifier) @call.name) . (argument_part)))
; `new Foo()`, `const Foo.named()`.
(new_expression (type_identifier) @call.name . (arguments))
(new_expression (type_identifier) @call.receiver . (identifier) @call.name . (arguments))
(const_object_expression (type_identifier) @call.name . (arguments))
(const_object_expression (type_identifier) @call.receiver . (identifier) @call.name . (arguments))
