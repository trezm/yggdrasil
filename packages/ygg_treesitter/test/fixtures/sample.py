"""Module docstring."""

import os

MAX_RETRIES = 3
default_name = "x"


# Helper comment.
def helper(value):
    return os.path.join(value, "x")


@dataclass
class Config:
    """Configuration."""

    name: str = "default"
    retries = MAX_RETRIES

    def __init__(self, name):
        super().__init__()
        self.name = name

    # Loads it.
    @classmethod
    @cache(size=10)
    async def load(cls, path):
        data = read_file(path)
        return cls.parse(data).validate()

    def outer(self):
        def inner():
            return helper(1)

        class Local:
            def method(self):
                pass

        return inner()


handler = lambda event: print(event)
