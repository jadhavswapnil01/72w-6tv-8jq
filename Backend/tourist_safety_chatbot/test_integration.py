"""
Test script for integrating Tourist Safety Chatbot with your existing server
"""
import asyncio
from tourist_safety_chatbot.models.schemas import ChatRequest, UserProfile, Location
from tourist_safety_chatbot.core.graph import chatbot

async def test_chatbot_integration():
    """Test the chatbot integration"""
    print("Testing Tourist Safety Chatbot Integration...")
    
    # Create test data
    location = Location(
        latitude=19.0760,
        longitude=72.8777,
        city="Mumbai",
        country="India",
        country_code="IN"
    )
    
    profile = UserProfile(
        user_id="integration_test",
        name="Integration Tester",
        location=location,
        emergency_contacts=[],
        health_problems=[],
        language_preference="en"
    )
    
    # Test different types of queries
    test_queries = [
        "What's the weather like?",
        "Is it safe to travel here?",
        "How do you say hello in Hindi?",
        "Where is the nearest hospital?",
        "Tell me about local culture"
    ]
    
    for query in test_queries:
        print(f"\nTesting: {query}")
        
        request = ChatRequest(
            message=query,
            user_profile=profile,
            conversation_id="integration_test"
        )
        
        try:
            response = await chatbot.process_chat(request)
            print(f"✅ Response received: {response.message[:100]}...")
            print(f"Query type: {response.query_type}")
        except Exception as e:
            print(f"❌ Error: {str(e)}")

if __name__ == "__main__":
    asyncio.run(test_chatbot_integration())
