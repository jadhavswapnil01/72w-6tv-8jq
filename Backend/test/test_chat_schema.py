"""The app sends no position when the guardian has none; the chat must still work."""
from tourist_safety_chatbot.models.schemas import ChatRequest


def test_profile_without_location_is_accepted():
    req = ChatRequest(message="Where is the nearest hospital?", user_profile={"user_id": "u1"})
    assert req.user_profile.location is None


def test_profile_with_location_keeps_it():
    req = ChatRequest(
        message="hi",
        user_profile={"user_id": "u1", "location": {"latitude": 18.52, "longitude": 73.85, "city": "Pune"}},
    )
    assert req.user_profile.location.city == "Pune"
