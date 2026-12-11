import 'dart:math';

/// Maximum size.
const maxSize = 10;

/// A shape.
@immutable
abstract class Shape {
  /// The name.
  final String name;

  const Shape(this.name);

  Shape.unit() : this('unit');

  factory Shape.circle(double r) => Circle(r);

  /// Area of the shape.
  double area();

  @override
  String toString() {
    final label = describe(name);
    return label.trim().toUpperCase();
  }

  int get sides => 0;

  bool operator ==(Object other) => other is Shape && other.name == name;
}

class Circle extends Shape {
  Circle(this.r) : super('circle');

  final double r;

  @override
  double area() {
    double square(double x) => x * x;
    final scale = (double k) => k * pi;
    return scale(square(r));
  }
}

mixin Logging on Shape {
  void log() => print(this.name);
}

extension ShapeX on Shape {
  bool get isRound => this is Circle;
  Shape copy() => Shape.unit()..log();
}

enum Kind {
  round,
  square;

  bool get isRound => this == Kind.round;
}

typedef Factory = Shape Function();

// Entry point.
void main() async {
  final shapes = <Shape>[Circle(1), const Circle(2), new Circle(3)];
  await Future.wait(shapes.map((s) => s.area()));
  helper<int>(shapes.first.area());
}
