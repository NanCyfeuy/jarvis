"""What the app that holds a phone and the server tell each other about its calendar."""

from pydantic import BaseModel, Field, field_validator

_MOST_ROWS = 5000
_MOST_INSTANCES = 500


def _cut(limit: int):
    # A long text of the calendar must not make the whole report fail.
    def cut(value: object) -> object:
        return value[:limit] if isinstance(value, str) else value

    return cut


class DeviceCalendarConnect(BaseModel):
    installation_id: str = Field(min_length=8, max_length=64)
    calendar_id: str = Field(min_length=1, max_length=64)
    calendar_name: str = Field(default="", max_length=255)
    account_name: str = Field(default="", max_length=255)


class _Texts(BaseModel):
    title: str = ""
    note: str | None = None
    place: str | None = None

    _title = field_validator("title", mode="before")(_cut(300))
    _note = field_validator("note", mode="before")(_cut(8000))
    _place = field_validator("place", mode="before")(_cut(1000))


class DeviceRow(_Texts):
    """A row of the events table of the phone."""

    row: int
    calendar_id: str
    sync_id: str | None = None
    start_ms: int | None = None
    end_ms: int | None = None
    duration: str | None = None
    all_day: bool = False
    time_zone: str | None = None
    rrule: str | None = None
    canceled: bool = False


class DeviceWritten(BaseModel):
    id: str = Field(max_length=36)
    version: str = Field(max_length=40)
    row: DeviceRow | None = None
    error: str | None = None

    _error = field_validator("error", mode="before")(_cut(300))


class DeviceCopyState(BaseModel):
    """A copy as it was found. One that is neither there nor gone is left out."""

    id: str = Field(max_length=36)
    gone: bool = False
    row: DeviceRow | None = None


class DeviceInstance(_Texts):
    """One time of an event of any calendar of the phone."""

    row: int
    begin_ms: int = Field(ge=0, le=10**14)
    end_ms: int = Field(ge=0, le=10**14)
    all_day: bool = False
    copy_of: str | None = Field(default=None, max_length=36)


class DeviceReport(BaseModel):
    installation_id: str = Field(max_length=64)
    calendar_id: str = Field(max_length=64)
    written: list[DeviceWritten] = Field(default_factory=list, max_length=_MOST_ROWS)
    deleted: list[str] = Field(default_factory=list, max_length=_MOST_ROWS)
    copies: list[DeviceCopyState] = Field(default_factory=list, max_length=_MOST_ROWS)
    # None when the phone could not tell, which keeps what it told before.
    instances: list[DeviceInstance] | None = None

    @field_validator("instances", mode="before")
    @classmethod
    def first_instances(cls, value: object) -> object:
        return value[:_MOST_INSTANCES] if isinstance(value, list) else value


class DeviceKnownCopy(BaseModel):
    row: int
    calendar_id: str
    sync_id: str | None = None
    title: str = ""
    start_ms: int | None = None


class DeviceEvent(BaseModel):
    """An event that has to go into the calendar of the phone."""

    id: str
    version: str
    title: str
    note: str | None
    place: str | None
    start_ms: int
    # One that repeats has a duration instead of an end.
    end_ms: int | None
    duration: str | None
    all_day: bool
    time_zone: str
    rrule: str | None
    copy_: DeviceKnownCopy | None = Field(default=None, serialization_alias="copy")


class DeviceCopy(BaseModel):
    id: str
    copy_: DeviceKnownCopy | None = Field(default=None, serialization_alias="copy")


class DeviceChanges(BaseModel):
    # False when no calendar of this installation is connected.
    active: bool
    calendar_id: str = ""
    account_name: str = ""
    events: list[DeviceEvent] = Field(default_factory=list)
    deleted: list[DeviceCopy] = Field(default_factory=list)
    copies: list[DeviceCopy] = Field(default_factory=list)


class DeviceReportResult(BaseModel):
    changed: int = 0
    deleted: int = 0
