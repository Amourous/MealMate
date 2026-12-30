-- ============================================================
-- MealMate - Neon migration (Neon Auth / Better Auth + Data API)
-- Run in: Neon Console > SQL Editor (project my-neon-project,
-- production branch), AFTER enabling Neon Auth + Data API.
-- Then run community_seed.sql to load public community recipes.
--
-- Differences from supabase_migration.sql:
--   * Better Auth user ids are TEXT (JWT `sub`), not UUIDs, and
--     there is no auth.users table to reference or trigger on.
--   * RLS uses auth.user_id() (text) instead of auth.uid().
--   * Policies are TO authenticated / TO anonymous and explicit
--     GRANTs are required, otherwise Data API returns
--     "permission denied".
--   * recipes.user_id is nullable so seeded public/community
--     recipes (no owner) can exist; app inserts always set it.
--   * recipes gains description / category / prep_time /
--     estimated_cost_per_serving, which community_seed.sql and
--     the frontend mapper already use but the old migration
--     never created.
-- Safe to re-run: tables use IF NOT EXISTS, policies are
-- dropped and recreated.
-- ============================================================

-- ------------------------------------------------------------
-- 1. PROFILES (keyed by Better Auth text user id; no trigger,
--    the app does not read/write this table yet)
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS profiles (
    id TEXT PRIMARY KEY DEFAULT auth.user_id(),
    name TEXT NOT NULL DEFAULT '',
    preferences JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- ------------------------------------------------------------
-- 2. INGREDIENTS / 3. TAGS (shared lookup tables)
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ingredients (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL UNIQUE,
    default_unit TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS tags (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);

-- ------------------------------------------------------------
-- 4. RECIPES
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS recipes (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id TEXT DEFAULT auth.user_id(),
    title TEXT NOT NULL,
    description TEXT,
    category TEXT,
    prep_time INTEGER,
    estimated_cost_per_serving REAL,
    instructions JSONB,
    default_servings INTEGER DEFAULT 1 CHECK (default_servings > 0),
    is_public BOOLEAN DEFAULT FALSE,
    author_name TEXT DEFAULT 'Unknown',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE (user_id, title)
);

CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_recipes_updated_at ON recipes;
CREATE TRIGGER trigger_recipes_updated_at
    BEFORE UPDATE ON recipes
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ------------------------------------------------------------
-- 5. RECIPE INGREDIENTS / 6. RECIPE TAGS (junctions)
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS recipe_ingredients (
    recipe_id BIGINT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
    ingredient_id BIGINT NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
    quantity REAL NOT NULL CHECK (quantity >= 0),
    unit TEXT NOT NULL,
    PRIMARY KEY (recipe_id, ingredient_id)
);

CREATE TABLE IF NOT EXISTS recipe_tags (
    recipe_id BIGINT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
    tag_id BIGINT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
    PRIMARY KEY (recipe_id, tag_id)
);

-- ------------------------------------------------------------
-- 7. MEAL PLANS / 8. MEAL PLAN ITEMS
--    (kept from the old schema; the SPA currently keeps the
--    weekly plan locally, the Express backend used these)
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS meal_plans (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id TEXT NOT NULL DEFAULT auth.user_id(),
    week_start_date DATE NOT NULL,
    weekly_budget REAL CHECK (weekly_budget >= 0),
    currency TEXT DEFAULT 'USD',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS meal_plan_items (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    meal_plan_id BIGINT NOT NULL REFERENCES meal_plans(id) ON DELETE CASCADE,
    day_of_week INTEGER NOT NULL CHECK (day_of_week BETWEEN 0 AND 6),
    meal_type TEXT NOT NULL,
    recipe_id BIGINT NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
    servings INTEGER DEFAULT 1 CHECK (servings > 0)
);

-- ------------------------------------------------------------
-- 9. PANTRY ITEMS
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS pantry_items (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id TEXT NOT NULL DEFAULT auth.user_id(),
    ingredient_id BIGINT NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
    quantity REAL NOT NULL CHECK (quantity >= 0),
    unit TEXT NOT NULL,
    expiry_date DATE,
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

DROP TRIGGER IF EXISTS trigger_pantry_items_updated_at ON pantry_items;
CREATE TRIGGER trigger_pantry_items_updated_at
    BEFORE UPDATE ON pantry_items
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ------------------------------------------------------------
-- 10. INGREDIENT PRICES
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ingredient_prices (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ingredient_id BIGINT NOT NULL UNIQUE REFERENCES ingredients(id) ON DELETE CASCADE,
    price_per_unit REAL NOT NULL CHECK (price_per_unit >= 0),
    currency TEXT DEFAULT 'USD',
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

DROP TRIGGER IF EXISTS trigger_ingredient_prices_updated_at ON ingredient_prices;
CREATE TRIGGER trigger_ingredient_prices_updated_at
    BEFORE UPDATE ON ingredient_prices
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ------------------------------------------------------------
-- 11. USER SETTINGS
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS user_settings (
    user_id TEXT PRIMARY KEY DEFAULT auth.user_id(),
    budget REAL DEFAULT 40,
    currency TEXT DEFAULT '€',
    recipe_servings_json JSONB DEFAULT '{}',
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

DROP TRIGGER IF EXISTS trigger_user_settings_updated_at ON user_settings;
CREATE TRIGGER trigger_user_settings_updated_at
    BEFORE UPDATE ON user_settings
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ------------------------------------------------------------
-- 12. ROW LEVEL SECURITY
-- ------------------------------------------------------------
ALTER TABLE profiles           ENABLE ROW LEVEL SECURITY;
ALTER TABLE recipes            ENABLE ROW LEVEL SECURITY;
ALTER TABLE meal_plans         ENABLE ROW LEVEL SECURITY;
ALTER TABLE meal_plan_items    ENABLE ROW LEVEL SECURITY;
ALTER TABLE pantry_items       ENABLE ROW LEVEL SECURITY;
ALTER TABLE user_settings      ENABLE ROW LEVEL SECURITY;
ALTER TABLE ingredients        ENABLE ROW LEVEL SECURITY;
ALTER TABLE ingredient_prices  ENABLE ROW LEVEL SECURITY;
ALTER TABLE tags               ENABLE ROW LEVEL SECURITY;
ALTER TABLE recipe_ingredients ENABLE ROW LEVEL SECURITY;
ALTER TABLE recipe_tags        ENABLE ROW LEVEL SECURITY;

-- Profiles: own row only
DROP POLICY IF EXISTS "Users can view own profile"   ON profiles;
DROP POLICY IF EXISTS "Users can insert own profile" ON profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON profiles;
CREATE POLICY "Users can view own profile"   ON profiles FOR SELECT TO authenticated USING (auth.user_id() = id);
CREATE POLICY "Users can insert own profile" ON profiles FOR INSERT TO authenticated WITH CHECK (auth.user_id() = id);
CREATE POLICY "Users can update own profile" ON profiles FOR UPDATE TO authenticated USING (auth.user_id() = id) WITH CHECK (auth.user_id() = id);

-- Recipes: own CRUD; public readable by signed-in and anonymous
DROP POLICY IF EXISTS "Users can view own recipes"    ON recipes;
DROP POLICY IF EXISTS "Anyone can view public recipes" ON recipes;
DROP POLICY IF EXISTS "Users can insert own recipes"  ON recipes;
DROP POLICY IF EXISTS "Users can update own recipes"  ON recipes;
DROP POLICY IF EXISTS "Users can delete own recipes"  ON recipes;
CREATE POLICY "Users can view own recipes"     ON recipes FOR SELECT TO authenticated USING (auth.user_id() = user_id OR is_public = TRUE);
CREATE POLICY "Anyone can view public recipes" ON recipes FOR SELECT TO anonymous     USING (is_public = TRUE);
CREATE POLICY "Users can insert own recipes"   ON recipes FOR INSERT TO authenticated WITH CHECK (auth.user_id() = user_id);
CREATE POLICY "Users can update own recipes"   ON recipes FOR UPDATE TO authenticated USING (auth.user_id() = user_id) WITH CHECK (auth.user_id() = user_id);
CREATE POLICY "Users can delete own recipes"   ON recipes FOR DELETE TO authenticated USING (auth.user_id() = user_id);

-- Settings / meal plans / pantry: private to each user.
-- FOR ALL covers the upsert in settingsApi (insert + update).
DROP POLICY IF EXISTS "Users can manage own settings"       ON user_settings;
DROP POLICY IF EXISTS "Users can manage own meal plans"     ON meal_plans;
DROP POLICY IF EXISTS "Users can manage own meal plan items" ON meal_plan_items;
DROP POLICY IF EXISTS "Users can manage own pantry"         ON pantry_items;
CREATE POLICY "Users can manage own settings"   ON user_settings FOR ALL TO authenticated
    USING (auth.user_id() = user_id) WITH CHECK (auth.user_id() = user_id);
CREATE POLICY "Users can manage own meal plans" ON meal_plans FOR ALL TO authenticated
    USING (auth.user_id() = user_id) WITH CHECK (auth.user_id() = user_id);
CREATE POLICY "Users can manage own meal plan items" ON meal_plan_items FOR ALL TO authenticated
    USING (meal_plan_id IN (SELECT id FROM meal_plans WHERE user_id = auth.user_id()))
    WITH CHECK (meal_plan_id IN (SELECT id FROM meal_plans WHERE user_id = auth.user_id()));
CREATE POLICY "Users can manage own pantry" ON pantry_items FOR ALL TO authenticated
    USING (auth.user_id() = user_id) WITH CHECK (auth.user_id() = user_id);

-- Shared lookup tables: anyone reads; signed-in users insert and
-- update (the app upserts ingredients/tags by name, which is
-- INSERT ... ON CONFLICT DO UPDATE under PostgREST).
DROP POLICY IF EXISTS "Anyone can view ingredients"       ON ingredients;
DROP POLICY IF EXISTS "Auth users can insert ingredients" ON ingredients;
DROP POLICY IF EXISTS "Auth users can update ingredients" ON ingredients;
DROP POLICY IF EXISTS "Anyone can view tags"              ON tags;
DROP POLICY IF EXISTS "Auth users can insert tags"        ON tags;
DROP POLICY IF EXISTS "Auth users can update tags"        ON tags;
DROP POLICY IF EXISTS "Anyone can view prices"            ON ingredient_prices;
CREATE POLICY "Anyone can view ingredients"       ON ingredients FOR SELECT TO authenticated, anonymous USING (TRUE);
CREATE POLICY "Auth users can insert ingredients" ON ingredients FOR INSERT TO authenticated WITH CHECK (TRUE);
CREATE POLICY "Auth users can update ingredients" ON ingredients FOR UPDATE TO authenticated USING (TRUE) WITH CHECK (TRUE);
CREATE POLICY "Anyone can view tags"              ON tags FOR SELECT TO authenticated, anonymous USING (TRUE);
CREATE POLICY "Auth users can insert tags"        ON tags FOR INSERT TO authenticated WITH CHECK (TRUE);
CREATE POLICY "Auth users can update tags"        ON tags FOR UPDATE TO authenticated USING (TRUE) WITH CHECK (TRUE);
CREATE POLICY "Anyone can view prices"            ON ingredient_prices FOR SELECT TO authenticated, anonymous USING (TRUE);

-- Junctions: readable when the parent recipe is public or own
-- (nested selects in recipesApi), writable only for own recipes.
DROP POLICY IF EXISTS "Anyone can view recipe_ingredients"        ON recipe_ingredients;
DROP POLICY IF EXISTS "Auth users can manage recipe_ingredients"  ON recipe_ingredients;
DROP POLICY IF EXISTS "Anyone can view recipe_tags"               ON recipe_tags;
DROP POLICY IF EXISTS "Auth users can manage recipe_tags"         ON recipe_tags;
CREATE POLICY "Anyone can view recipe_ingredients" ON recipe_ingredients FOR SELECT TO authenticated, anonymous
    USING (recipe_id IN (SELECT id FROM recipes WHERE is_public = TRUE OR user_id = auth.user_id()));
CREATE POLICY "Auth users can manage recipe_ingredients" ON recipe_ingredients FOR ALL TO authenticated
    USING (recipe_id IN (SELECT id FROM recipes WHERE user_id = auth.user_id()))
    WITH CHECK (recipe_id IN (SELECT id FROM recipes WHERE user_id = auth.user_id()));
CREATE POLICY "Anyone can view recipe_tags" ON recipe_tags FOR SELECT TO authenticated, anonymous
    USING (recipe_id IN (SELECT id FROM recipes WHERE is_public = TRUE OR user_id = auth.user_id()));
CREATE POLICY "Auth users can manage recipe_tags" ON recipe_tags FOR ALL TO authenticated
    USING (recipe_id IN (SELECT id FROM recipes WHERE user_id = auth.user_id()))
    WITH CHECK (recipe_id IN (SELECT id FROM recipes WHERE user_id = auth.user_id()));

-- ------------------------------------------------------------
-- 13. GRANTS (required by Neon Data API; RLS still applies)
-- ------------------------------------------------------------
GRANT SELECT, INSERT, UPDATE, DELETE ON profiles, recipes, meal_plans,
    meal_plan_items, pantry_items, user_settings, ingredients, tags,
    recipe_ingredients, recipe_tags TO authenticated;
GRANT SELECT ON ingredient_prices TO authenticated;

GRANT SELECT ON recipes, ingredients, tags, ingredient_prices,
    recipe_ingredients, recipe_tags TO anonymous;

GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
