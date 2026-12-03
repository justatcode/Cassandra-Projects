from collections.abc import Iterator, Sequence
from datetime import datetime
from typing import Generic, Protocol, TypeVar
from uuid import UUID

class Row(Protocol):
    status: str | None
    message: str | None
    updated_at: datetime | None
    notification_id: UUID | None
    kind: str | None
    created_at: datetime | None

_RowT = TypeVar("_RowT", covariant=True)

class ResultSet(Generic[_RowT]):
    def one(self) -> _RowT | None: ...
    def __iter__(self) -> Iterator[_RowT]: ...

class PreparedStatement:
    pass

class Session:
    def execute(
        self,
        query: str | PreparedStatement,
        parameters: Sequence[object] | None = ...,
    ) -> ResultSet[Row]: ...
    def prepare(self, query: str) -> PreparedStatement: ...
    def set_keyspace(self, keyspace: str) -> None: ...

class Cluster:
    def __init__(
        self,
        contact_points: Sequence[str] | None = ...,
        port: int = ...,
        connect_timeout: float = ...,
    ) -> None: ...
    def connect(self, keyspace: str | None = ...) -> Session: ...
    def shutdown(self) -> None: ...
