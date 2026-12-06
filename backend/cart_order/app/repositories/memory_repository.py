from contextlib import contextmanager
from copy import deepcopy
from datetime import datetime, timezone
from decimal import Decimal
from threading import RLock


class MemoryRepository:
    '''
    Fake repository used for local development.

    Its methods imitate the database operations your order service needs.
    Later, we will create a PostgreSQL repository with the same methods.
    '''

    def __init__(self):
        self._lock = RLock()
        self.products = {
            1: {
                "id": 1, "name": "Football",
                "price": Decimal("2500.00"), "stock": 10
            },
            2: {
                "id": 2, "name": "Basketball",
                "price": Decimal("3000.00"), "stock": 8
            },
            5: {
                "id": 5, "name": "Yoga Mat",
                "price": Decimal("2000.00"), "stock": 15
            },
        }
        self.orders = {}
        self.order_items = []
        self._next_order_id = 1
        self._next_item_id = 1

    @contextmanager
    def transaction(self):
        '''
        Simulates a database transaction.
        If an exception occurs, all in-memory changes are rolled back.
        '''
        with self._lock:
            snapshot = (
                deepcopy(self.products),
                deepcopy(self.orders),
                deepcopy(self.order_items),
                self._next_order_id,
                self._next_item_id,
            )
            try:
                yield
            except Exception:
                (
                    self.products,
                    self.orders,
                    self.order_items,
                    self._next_order_id,
                    self._next_item_id,
                ) = snapshot
                raise

    def get_product(self, product_id):
        product = self.products.get(product_id)
        return deepcopy(product) if product else None

    def find_order_by_token(self, order_token):
        for order in self.orders.values():
            if order["order_token"] == order_token:
                return deepcopy(order)
        return None

    def create_order(self, user_id, order_token, total):
        order_id = self._next_order_id
        self._next_order_id += 1

        order = {
            "id": order_id,
            "user_id": user_id,
            "order_token": order_token,
            "total": total,
            "status": "confirmed",
            "created_at": datetime.now(timezone.utc),
        }
        self.orders[order_id] = order
        return order_id

    def decrease_stock_if_available(self, product_id, quantity):
        product = self.products.get(product_id)
        if product is None or product["stock"] < quantity:
            return False

        product["stock"] -= quantity
        return True

    def create_order_item(self, order_id, product_id, quantity, unit_price):
        item = {
            "id": self._next_item_id,
            "order_id": order_id,
            "product_id": product_id,
            "quantity": quantity,
            "unit_price": unit_price,
        }
        self._next_item_id += 1
        self.order_items.append(item)

    def get_order_details(self, order_id, user_id):
        order = self.orders.get(order_id)
        if order is None or order["user_id"] != user_id:
            return None

        result = self._serialize_order(order)
        result["items"] = []

        for item in self.order_items:
            if item["order_id"] == order_id:
                product = self.products.get(item["product_id"], {})
                result["items"].append({
                    "product_id": item["product_id"],
                    "product_name": product.get("name", "Unknown product"),
                    "quantity": item["quantity"],
                    "unit_price": f'{item["unit_price"]:.2f}',
                    "subtotal": f'{item["unit_price"] * item["quantity"]:.2f}',
                })

        return result

    def list_orders_for_user(self, user_id):
        matching = [
            order for order in self.orders.values()
            if order["user_id"] == user_id
        ]
        matching.sort(key=lambda order: order["id"], reverse=True)
        return [
            self.get_order_details(order["id"], user_id)
            for order in matching
        ]

    @staticmethod
    def _serialize_order(order):
        return {
            "id": order["id"],
            "user_id": order["user_id"],
            "order_token": order["order_token"],
            "total": f'{order["total"]:.2f}',
            "status": order["status"],
            "created_at": order["created_at"].isoformat(),
        }
