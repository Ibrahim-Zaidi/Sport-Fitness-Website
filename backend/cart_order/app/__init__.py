from flask import Flask, jsonify

from app.config import Config
from app.errors import AppError
from app.repositories.memory_repository import MemoryRepository
from app.routes.orders import orders_blueprint
from app.services.order_service import OrderService


def create_app(repository=None):
    app = Flask(__name__)
    app.config.from_object(Config)

    # Replace MemoryRepository with a PostgreSQL repository during integration.
    repository = repository or MemoryRepository()
    app.extensions["order_repository"] = repository
    app.extensions["order_service"] = OrderService(repository)

    app.register_blueprint(orders_blueprint)

    @app.errorhandler(AppError)
    def handle_app_error(error):
        return jsonify({
            "success": False,
            "error": error.code,
            "message": error.message
        }), error.status_code

    @app.errorhandler(404)
    def handle_not_found(_error):
        return jsonify({
            "success": False,
            "error": "NOT_FOUND",
            "message": "The requested endpoint does not exist."
        }), 404

    @app.errorhandler(500)
    def handle_server_error(_error):
        return jsonify({
            "success": False,
            "error": "INTERNAL_SERVER_ERROR",
            "message": "An unexpected server error occurred."
        }), 500

    @app.get("/api/health")
    def health():
        return jsonify({"success": True, "status": "healthy"}), 200

    return app
