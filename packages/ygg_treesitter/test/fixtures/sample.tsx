// A button.
export function Button({ label }: Props) {
  const onClick = () => track("click");
  return <button onClick={onClick}>{format(label)}</button>;
}

export class Panel extends React.Component<Props> {
  render() {
    return <div>{this.props.children}</div>;
  }
}
