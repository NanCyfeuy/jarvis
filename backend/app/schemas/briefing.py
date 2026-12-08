from datetime import datetime
from typing import Literal

from pydantic import BaseModel

from app.schemas.preference import ProactivityLevel

InsightSeverity = Literal["low", "medium", "high"]
BriefingGenerator = Literal["llm", "deterministic"]


class ProactiveInsightOut(BaseModel):
    code: str
    severity: InsightSeverity
    title: str
    message: str
    count: int = 0


class ProactiveInsightsResponse(BaseModel):
    briefing_date: str
    timezone: str
    proactivity_level: ProactivityLevel
    quiet_hours_active: bool
    insights: list[ProactiveInsightOut]


class DailyBriefingOut(BaseModel):
    id: str
    briefing_date: str
    timezone: str
    language: str
    summary_text: str
    highlights: list[str]
    insights: list[ProactiveInsightOut]
    generated_by: BriefingGenerator
    cached: bool
    quiet_hours_active: bool
    proactivity_level: ProactivityLevel
    created_at: datetime
    updated_at: datetime
