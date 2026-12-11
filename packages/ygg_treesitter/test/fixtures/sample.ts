/** A shape. */
export interface Shape {
  area(): number;
  name: string;
}

export type Id = string | number;

enum Color {
  Red,
}

@Component({ selector: "x" })
export class Circle implements Shape {
  name = "circle";
  private readonly onResize = (size: number): void => {
    this.redraw<number>(size);
  };

  constructor(private radius: number) {
    super();
  }

  @memo
  area(): number {
    return Math.PI * square(this.radius);
  }
}

export abstract class Base {
  abstract render(): void;
}

namespace Geometry.Utils {
  export function scale(s: Shape, k: number): Shape {
    return new Scaled(s, k);
  }
}

declare function external(x: number): void;

export const build = <T,>(items: T[]): Circle => {
  return items.map((i) => make(i)).reduce(merge);
};
