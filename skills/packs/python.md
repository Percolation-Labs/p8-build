# Python pack

These rules add to `code-quality.md`. They apply to all Python in the project.

## Typing

- Every function and method has type annotations on every parameter and on the return, including `-> None`. `p8 check` fails any that does not.
- Never use `Any`, a bare `dict`, a bare `list` or a bare `tuple` in a signature. Give the element types, or better, a named type.
- No `# type: ignore` and no `cast` to silence the checker. Fix the type.
- Use `X | None`, never an untyped default of `None`.
- Class attributes and module constants are annotated where the type is not obvious from the value.

## Data

- Data that crosses a boundary is a declared model, never a loose dictionary.
- Inside the code use frozen dataclasses for values, as the contracts do. Use `Enum` or `Literal` for a closed set of choices, never free strings.
- At the edge of the system, where data arrives from outside, use Pydantic models. They validate what comes in.

## FastAPI

- Every request body, query object and response is a Pydantic model. Every route declares `response_model`.
- A route function never takes or returns a raw `dict`.
- Routes are thin. They turn a request model into a call on a domain interface and turn the result into a response model. No domain logic lives in a route.
- Dependencies come in through `Depends`, built from the contracts. A route never constructs a domain part itself.
- Errors from the domain map to HTTP errors in one place.

## Shape of the code

- Interfaces are `typing.Protocol` classes. Implementations live in `_impl` and expose `build(...)`.
- Composition over inheritance. No inheritance between implementations.
- No work at import time. Importing a module opens no file, no socket and no database.
- Standard library first. A new dependency needs a clause.
