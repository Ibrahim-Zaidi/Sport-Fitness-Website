require("dotenv").config();

const express = require("express");
const cors = require("cors");
const pool = require("./config/database");

const userRoutes = require("./routes/users");
const productRoutes = require("./routes/products");

const app = express();

app.use(cors());
app.use(express.json());

// HOME
app.get("/", (req, res) => {
    res.json({
        message: "Welcome to Sport & Fitness API"
    });
});

// USER APIs
app.use("/api/users", userRoutes);

// PRODUCT APIs
app.use("/api", productRoutes);

const PORT = process.env.PORT || 3000;

async function startServer() {
    try {
        await pool.query("SELECT 1");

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