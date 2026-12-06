require("dotenv").config();

const os = require("os");
const express = require("express");
const cors = require("cors");
const pool = require("./config/database");

const userRoutes = require("./routes/users");
const productRoutes = require("./routes/products");
const cartRoutes = require("./routes/cart");
const orderRoutes = require("./routes/orders");

const app = express();

app.use(cors());
app.use(express.json());
app.use((req, res, next) => {
    res.setHeader("X-Served-By", os.hostname());
    next();
});

// HOME
app.get("/", (req, res) => {
    res.json({
        message: "Welcome to Sport & Fitness API"
    });
});

// USER APIs
app.use("/api/users", userRoutes);
app.use("/api", userRoutes);

// PRODUCT, CART & ORDER APIs
app.use("/api", productRoutes);
app.use("/api", cartRoutes);
app.use("/api", orderRoutes);

const PORT = process.env.PORT || 3000;

async function startServer() {
    try {
        await pool.query("SELECT 1");
        await pool.query(`
            CREATE TABLE IF NOT EXISTS cart_items (
                id         SERIAL PRIMARY KEY,
                user_id    INT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                product_id INT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
                quantity   INT NOT NULL CHECK (quantity > 0),
                UNIQUE (user_id, product_id)
            )
        `);

        console.log("Database connected successfully");

        app.listen(PORT, "0.0.0.0", () => {
            console.log(`Server running on port ${PORT}`);
        });

    } catch (error) {
        console.error(
            "Database connection failed:",
            error.message
        );

        process.exit(1);
    }
}

startServer();