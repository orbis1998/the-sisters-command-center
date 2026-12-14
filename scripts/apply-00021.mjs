import postgres from "postgres";
import fs from "fs";
import path from "path";

const env = fs.readFileSync(".env", "utf8");
const databaseUrl = env
  .split(/\r?\n/)
  .find((line) => line.startsWith("DATABASE_URL="))
  ?.slice("DATABASE_URL=".length);

const sql = postgres(databaseUrl, { ssl: "require", prepare: false });
const text = fs.readFileSync(
  path.join("supabase", "migrations", "00021_submit_manager_weekly_report.sql"),
  "utf8",
);
await sql.unsafe(text);
console.log("00021 applied");
await sql.end();
