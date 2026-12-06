from flask import Blueprint, current_app, jsonify, request

from app.auth import get_current_user_id
from app.errors import ValidationError
from app.validators import validate_checkout_payload


orders_blueprint = Blueprint("orders", __name__)


def _service():
    return current_app.extensions["order_service"]


@orders_blueprint.post("/api/orders")
def create_order():
    user_id = get_current_user_id()

    if not request.is_json:
        raise ValidationError("Content-Type must be application/json.")

    payload = request.get_json(silent=True)
    validated = validate_checkout_payload(
        payload,
        header_idempotency_key=request.headers.get("Idempotency-Key"),
    )

    order = _service().create_order(
        user_id=user_id,
        items=validated["items"],
        order_token=validated["order_token"],
    )

    is_duplicate = order.pop("duplicate_request", False)
    response = {
        "success": True,
        "order": order,
        "message": (
            "This order was already processed."
            if is_duplicate else "Order created successfully."
        ),
    }
    return jsonify(response), 200 if is_duplicate else 201


@orders_blueprint.get("/api/orders")
def get_order_history():
    user_id = get_current_user_id()
    orders = _service().get_order_history(user_id)
    return jsonify({
        "success": True,
        "orders": orders,
    }), 200


@orders_blueprint.get("/api/orders/<int:order_id>")
def get_order(order_id):
    user_id = get_current_user_id()
    order = _service().get_order(user_id, order_id)
    return jsonify({
        "success": True,
        "order": order,
    }), 200
