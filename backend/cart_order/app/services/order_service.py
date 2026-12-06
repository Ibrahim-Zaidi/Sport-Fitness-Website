from decimal import Decimal, ROUND_HALF_UP

from app.errors import (
    ConflictError,
    InsufficientStockError,
    NotFoundError,
)


class OrderService:
    def __init__(self, repository):
        self.repository = repository

    def create_order(self, user_id, items, order_token):
        # The transaction makes order creation and stock changes all-or-nothing.
        with self.repository.transaction():
            existing_order = self.repository.find_order_by_token(order_token)

            if existing_order:
                if existing_order["user_id"] != user_id:
                    raise ConflictError(
                        "This order_token has already been used by another user.",
                        "ORDER_TOKEN_ALREADY_USED",
                    )

                # Same user + same token: return the original order.
                existing = self.repository.get_order_details(
                    existing_order["id"], user_id
                )
                existing["duplicate_request"] = True
                return existing

            products_and_quantities = []
            total = Decimal("0.00")

            # Read current prices from the repository, never from the browser.
            for item in items:
                product = self.repository.get_product(item["product_id"])
                if product is None:
                    raise NotFoundError(
                        f'Product {item["product_id"]} does not exist.'
                    )

                if product["stock"] < item["quantity"]:
                    raise InsufficientStockError(product["name"])

                subtotal = product["price"] * item["quantity"]
                total += subtotal
                products_and_quantities.append((product, item["quantity"]))

            total = total.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

            order_id = self.repository.create_order(
                user_id=user_id,
                order_token=order_token,
                total=total,
            )

            # Decrease stock and save each order item within the same transaction.
            for product, quantity in products_and_quantities:
                updated = self.repository.decrease_stock_if_available(
                    product["id"], quantity
                )
                if not updated:
                    # Another request may have changed stock.
                    raise InsufficientStockError(product["name"])

                self.repository.create_order_item(
                    order_id=order_id,
                    product_id=product["id"],
                    quantity=quantity,
                    unit_price=product["price"],
                )

            return self.repository.get_order_details(order_id, user_id)

    def get_order_history(self, user_id):
        return self.repository.list_orders_for_user(user_id)

    def get_order(self, user_id, order_id):
        order = self.repository.get_order_details(order_id, user_id)
        if order is None:
            raise NotFoundError("Order not found.")
        return order
