from uuid import UUID

from app.errors import ValidationError


def _positive_integer(value, field_name):
    # bool is a subclass of int in Python, so reject it explicitly.
    if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
        raise ValidationError(f"{field_name} must be a positive integer.")
    return value


def validate_checkout_payload(payload, header_idempotency_key=None):
    if not isinstance(payload, dict):
        raise ValidationError("The request body must be a JSON object.")

    raw_items = payload.get("items")
    if not isinstance(raw_items, list) or not raw_items:
        raise ValidationError("'items' must be a non-empty list.")

    # Accept the token either in the JSON body or in the standard header.
    raw_token = payload.get("order_token") or header_idempotency_key
    if not isinstance(raw_token, str) or not raw_token.strip():
        raise ValidationError(
            "A UUID order_token is required in the JSON body or Idempotency-Key header."
        )

    try:
        order_token = str(UUID(raw_token.strip()))
    except (ValueError, AttributeError):
        raise ValidationError("'order_token' must be a valid UUID.")

    # Combine repeated product IDs, so the same product is processed once.
    combined_items = {}
    for index, item in enumerate(raw_items):
        if not isinstance(item, dict):
            raise ValidationError(f"Item {index + 1} must be a JSON object.")

        product_id = _positive_integer(
            item.get("product_id"), f"items[{index}].product_id"
        )
        quantity = _positive_integer(
            item.get("quantity"), f"items[{index}].quantity"
        )

        combined_items[product_id] = combined_items.get(product_id, 0) + quantity

    return {
        "items": [
            {"product_id": product_id, "quantity": quantity}
            for product_id, quantity in combined_items.items()
        ],
        "order_token": order_token,
    }
