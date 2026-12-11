import mod

registry = {}
handler = mod.Handler()


class Service(Base, mod.Mixin, Generic[T], metaclass=Meta):
    def handle(self, request, timeout: int, *args, client: Optional[Client] = None, **kw):
        session = Session(request)
        parser = mod.Parser()
        result = compute()
        first, second = 1, 2
        for index, item in enumerate(args):
            pass
        with open(request) as stream:
            pass
        try:
            pass
        except ValueError as error:
            pass
        typed: Response = respond()
        squares = [value * value for value in args]
        callback = lambda event: event


def first_of[T](items: list[T]) -> T:
    return items[0]
