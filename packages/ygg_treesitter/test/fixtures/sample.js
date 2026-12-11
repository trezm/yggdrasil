import { thing } from "./thing.js";

/**
 * Adds numbers.
 */
export function add(a, b) {
  return sum(a, b);
}

export const double = (x) => mul(x, 2);
const triple = function (x) {
  return x * 3;
};
let first = 1, second = () => 2;

// The widget.
export default class Widget extends Base {
  static count = 0;
  onClick = (event) => {
    this.emit("click", event);
  };

  constructor(props) {
    super(props);
    this.state = new State(props);
  }

  async *items() {
    yield* this.store?.list();
  }

  get size() {
    return this.items.length;
  }
}

const api = {
  fetch() {
    return http.get("/x").then(parse);
  },
  "save-all": async () => {
    await new db.Batch().commit();
  },
};

function* outer() {
  function inner() {}
  inner();
}
