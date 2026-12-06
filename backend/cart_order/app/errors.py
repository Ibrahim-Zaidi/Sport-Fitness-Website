class AppError(Exception):
    def __init__(self, message, code="APPLICATION_ERROR", status_code=400):
        super().__init__(message)
        self.message = message
        self.code = code
        self.status_code = status_code


class ValidationError(AppError):
    def __init__(self, message, code="INVALID_REQUEST"):
        super().__init__(message, code, 400)


class AuthenticationError(AppError):
    def __init__(self, message="Authentication is required."):
        super().__init__(message, "UNAUTHORIZED", 401)


class NotFoundError(AppError):
    def __init__(self, message="The requested resource was not found."):
        super().__init__(message, "NOT_FOUND", 404)


class ConflictError(AppError):
    def __init__(self, message, code="CONFLICT"):
        super().__init__(message, code, 409)


class InsufficientStockError(ConflictError):
    def __init__(self, product_name):
        super().__init__(
            f"Not enough stock for {product_name}.",
            "INSUFFICIENT_STOCK"
        )
