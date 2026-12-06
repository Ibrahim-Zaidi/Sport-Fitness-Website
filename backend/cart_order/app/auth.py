from flask import request

from app.errors import AuthenticationError


# TEMPORARY AUTHENTICATION FOR LOCAL TESTING ONLY.
# Replace this function with Person 2's real token-verification function.
DEMO_TOKENS = {
    "demo-token-1": 1,
    "demo-token-2": 2,
    "demo-token-3": 3,
}


def get_current_user_id():
    authorization = request.headers.get("Authorization", "")
    scheme, _, token = authorization.partition(" ")

    if scheme.lower() != "bearer" or not token:
        raise AuthenticationError(
            "Send an authentication token using: Authorization: Bearer <token>"
        )

    user_id = DEMO_TOKENS.get(token)
    if user_id is None:
        raise AuthenticationError("The supplied authentication token is invalid.")

    return user_id
