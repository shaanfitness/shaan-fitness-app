"""Writes supabase/migrations/20261209000047_more_foods.sql: more everyday foods for the general food list (Andhra and
South Indian meals, North Indian dishes, snacks, sweets, drinks, fruit, nuts, eating out). Typical home or restaurant
servings; values are usual estimates for those servings. Foods already on the list are left as they are.

Usage: python3 scripts/make-foods.py
"""
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "supabase" / "migrations" / "20261209000047_more_foods.sql"
NV = False  # non-veg
# name, quantity, unit, kcal, protein, fat, carbs, fibre, veg
FOODS = [
    # Breakfast and tiffin
    ("Pesarattu", 1, "piece", 140, 7, 3.5, 20, 3, True), ("Masala dosa", 1, "piece", 300, 6, 12, 42, 3, True),
    ("Rava dosa", 1, "piece", 180, 4, 7, 26, 1, True), ("Onion uttapam", 1, "piece", 200, 5, 6, 31, 2, True),
    ("Set dosa", 1, "piece", 120, 3, 3, 21, 1, True), ("Ragi dosa", 1, "piece", 110, 3, 3, 18, 2, True),
    ("Medu vada", 1, "piece", 135, 4, 8, 12, 2, True), ("Mysore bonda", 1, "piece", 110, 2.5, 6, 12, 0.5, True),
    ("Punugulu (5 pieces)", 5, "piece", 180, 4, 9, 21, 1, True), ("Ven pongal", 1, "cup", 300, 8, 10, 44, 2, True),
    ("Rava idli", 1, "piece", 90, 2.5, 3, 13, 0.5, True), ("Semiya upma", 1, "cup", 230, 5, 7, 37, 1.5, True),
    ("Lemon rice", 1, "cup", 290, 5, 9, 46, 1.5, True), ("Pulihora (tamarind rice)", 1, "cup", 320, 5, 11, 50, 2, True),
    ("Curd rice", 1, "cup", 230, 7, 6, 36, 0.5, True), ("Coconut chutney", 30, "g", 70, 1, 6, 3, 1.5, True),
    ("Peanut chutney", 30, "g", 95, 4, 7, 4, 1.5, True), ("Tomato chutney", 30, "g", 40, 0.7, 2.5, 4, 0.8, True),
    ("Gongura pachadi", 15, "g", 45, 0.5, 4, 2, 1, True), ("Avakaya (mango pickle)", 15, "g", 50, 0.3, 5, 1.5, 0.5, True),
    # Meals
    ("Sambar", 1, "cup", 130, 6, 4, 18, 4, True), ("Rasam", 1, "cup", 60, 2, 2, 8, 1, True),
    ("Pappu (dal tadka)", 1, "cup", 200, 10, 6, 26, 5, True), ("Tomato pappu", 1, "cup", 190, 9, 6, 25, 4, True),
    ("Palakura pappu (spinach dal)", 1, "cup", 180, 10, 5, 23, 5, True), ("Majjiga pulusu", 1, "cup", 110, 3, 6, 10, 1, True),
    ("Gutti vankaya curry", 150, "g", 210, 4, 15, 15, 5, True), ("Bendakaya fry (okra)", 100, "g", 140, 2, 10, 10, 3, True),
    ("Dondakaya fry (ivy gourd)", 100, "g", 130, 2, 9, 10, 3, True), ("Aloo fry", 100, "g", 170, 2, 9, 21, 2, True),
    ("Cabbage poriyal", 100, "g", 90, 2, 6, 8, 3, True), ("Mixed vegetable curry", 150, "g", 160, 4, 9, 16, 5, True),
    ("Chana masala", 1, "cup", 280, 12, 10, 36, 10, True), ("Rajma masala", 1, "cup", 260, 12, 8, 34, 10, True),
    ("Palak paneer", 1, "cup", 290, 14, 22, 10, 4, True), ("Paneer butter masala", 1, "cup", 380, 14, 30, 14, 2, True),
    ("Kadai paneer", 1, "cup", 330, 15, 25, 12, 3, True), ("Paneer bhurji", 100, "g", 270, 15, 20, 6, 1, True),
    ("Dal makhani", 1, "cup", 300, 11, 16, 28, 8, True), ("Aloo gobi", 150, "g", 160, 4, 8, 18, 4, True),
    ("Soya chunks curry", 1, "cup", 210, 18, 8, 15, 5, True), ("Sprouts salad", 100, "g", 110, 7, 1.5, 18, 4, True),
    ("Tofu", 100, "g", 76, 8, 4.8, 1.9, 0.3, True),
    ("Egg curry (2 eggs)", 1, "serving", 280, 15, 20, 9, 2, NV), ("Egg bhurji (2 eggs)", 1, "serving", 220, 13, 17, 4, 1, NV),
    ("Omelette (2 eggs)", 1, "serving", 190, 13, 14, 2, 0.5, NV), ("Egg white omelette (4 whites)", 1, "serving", 75, 15, 0.5, 1.5, 0, NV),
    ("Chicken curry", 1, "cup", 320, 28, 20, 8, 2, NV), ("Andhra chicken fry", 100, "g", 260, 24, 16, 5, 1, NV),
    ("Chicken 65", 100, "g", 290, 20, 18, 12, 1, NV), ("Tandoori chicken (leg piece)", 1, "piece", 260, 32, 13, 4, 0.5, NV),
    ("Chicken thigh (cooked)", 100, "g", 210, 26, 11, 0, 0, NV), ("Chicken liver (cooked)", 100, "g", 170, 25, 6.5, 1, 0, NV),
    ("Mutton curry", 1, "cup", 360, 28, 24, 7, 1.5, NV), ("Keema", 1, "cup", 340, 24, 24, 7, 2, NV),
    ("Fish curry (Andhra style)", 1, "cup", 260, 24, 15, 7, 2, NV), ("Fish fry", 100, "g", 230, 22, 13, 6, 0.5, NV),
    ("Rohu fish (cooked)", 100, "g", 130, 20, 5, 0, 0, NV), ("Salmon (cooked)", 100, "g", 206, 22, 12, 0, 0, NV),
    ("Tuna, canned in water", 100, "g", 116, 26, 1, 0, 0, NV), ("Prawn curry", 1, "cup", 250, 24, 14, 7, 1.5, NV),
    ("Crab curry", 1, "cup", 220, 22, 12, 6, 1, NV),
    # Rice and biryani
    ("Chicken biryani", 1, "plate", 520, 24, 18, 64, 2, NV), ("Mutton biryani", 1, "plate", 600, 26, 26, 64, 2, NV),
    ("Egg biryani", 1, "plate", 480, 18, 16, 64, 2, NV), ("Veg biryani", 1, "plate", 420, 9, 14, 64, 4, True),
    ("Bagara rice", 1, "cup", 300, 5, 9, 50, 1, True), ("Jeera rice", 1, "cup", 260, 5, 6, 46, 1, True),
    ("Veg pulao", 1, "cup", 260, 6, 7, 43, 3, True), ("Quinoa (cooked)", 100, "g", 120, 4.4, 1.9, 21, 2.8, True),
    ("Foxtail millet (cooked)", 100, "g", 120, 3.5, 1, 23, 2, True), ("Ragi mudde (ragi ball)", 1, "piece", 200, 4.5, 1, 43, 5, True),
    # Breads
    ("Paratha, plain", 1, "piece", 260, 5, 13, 32, 3, True), ("Aloo paratha", 1, "piece", 300, 6, 14, 38, 3.5, True),
    ("Puri", 1, "piece", 100, 1.8, 6, 10, 0.5, True), ("Naan", 1, "piece", 260, 8, 5, 45, 2, True),
    ("Butter naan", 1, "piece", 310, 8, 10, 46, 2, True), ("Jowar roti", 1, "piece", 110, 3.5, 1, 22, 3, True),
    ("Bajra roti", 1, "piece", 120, 3.5, 2, 22, 3, True), ("Multigrain bread", 1, "slice", 75, 3.5, 1, 13, 2, True),
    ("Pav", 1, "piece", 110, 3.5, 1.5, 20, 1, True),
    # Snacks and eating out
    ("Samosa", 1, "piece", 260, 4, 17, 24, 2.5, True), ("Mirchi bajji", 1, "piece", 140, 3, 9, 13, 2, True),
    ("Onion pakoda", 100, "g", 320, 7, 20, 30, 3, True), ("Pani puri (6 pieces)", 6, "piece", 220, 4, 8, 34, 3, True),
    ("Bhel puri", 1, "plate", 280, 6, 10, 42, 4, True), ("Pav bhaji", 1, "plate", 480, 11, 20, 64, 8, True),
    ("Vada pav", 1, "piece", 300, 6, 14, 38, 3, True), ("Dhokla (2 pieces)", 2, "piece", 130, 5, 3.5, 20, 1.5, True),
    ("Murukku", 30, "g", 150, 3, 8, 17, 1, True), ("Banana chips", 30, "g", 160, 0.7, 10, 17, 2, True),
    ("Marie biscuit", 1, "piece", 30, 0.5, 0.8, 5.3, 0.1, True), ("Digestive biscuit", 1, "piece", 70, 1, 3, 10, 0.5, True),
    ("Popcorn, plain", 1, "cup", 30, 1, 0.4, 6, 1.2, True), ("Makhana, roasted", 30, "g", 110, 3, 1, 22, 3, True),
    ("Peanut chikki", 1, "piece", 120, 4, 6, 13, 1, True), ("Instant noodles", 1, "pack", 320, 7, 13, 44, 2, True),
    ("Protein bar (check your brand)", 1, "piece", 220, 20, 8, 22, 5, True), ("Pizza, cheese", 1, "slice", 270, 11, 10, 33, 2, True),
    ("Veg burger", 1, "piece", 350, 9, 14, 46, 3, True), ("Chicken burger", 1, "piece", 420, 20, 18, 42, 2, NV),
    ("French fries (medium)", 1, "serving", 365, 4, 17, 48, 4.4, True), ("Veg momos (6 pieces)", 6, "piece", 220, 6, 5, 36, 2, True),
    ("Chicken momos (6 pieces)", 6, "piece", 260, 15, 8, 32, 1, NV), ("Veg fried rice", 1, "plate", 400, 8, 14, 60, 3, True),
    ("Chicken fried rice", 1, "plate", 470, 18, 16, 62, 2, NV), ("Veg hakka noodles", 1, "plate", 420, 9, 15, 62, 3, True),
    ("Chicken shawarma", 1, "piece", 450, 26, 20, 40, 3, NV), ("Veg grilled sandwich", 1, "piece", 250, 8, 9, 34, 3, True),
    # Sweets
    ("Pootharekulu", 1, "piece", 120, 1, 5, 18, 0.3, True), ("Bobbatlu (puran poli)", 1, "piece", 280, 6, 9, 46, 3, True),
    ("Ariselu", 1, "piece", 150, 1.5, 6, 23, 0.5, True), ("Gulab jamun", 1, "piece", 150, 2, 6, 22, 0.3, True),
    ("Rasgulla", 1, "piece", 120, 2, 2, 24, 0, True), ("Besan laddu", 1, "piece", 180, 3.5, 10, 20, 1, True),
    ("Kaju katli", 1, "piece", 60, 1, 3, 7, 0.2, True), ("Jalebi", 50, "g", 200, 1, 8, 31, 0.3, True),
    ("Payasam / kheer", 1, "cup", 250, 6, 8, 38, 0.5, True), ("Suji halwa", 100, "g", 330, 4, 15, 45, 1, True),
    ("Mysore pak", 1, "piece", 190, 2, 14, 15, 0.5, True), ("Ice cream, vanilla", 1, "scoop", 140, 2.5, 7, 17, 0.4, True),
    ("Dark chocolate 70%", 20, "g", 120, 1.6, 8.5, 9, 2.2, True), ("Milk chocolate", 20, "g", 108, 1.5, 6, 12, 0.5, True),
    # Drinks
    ("Filter coffee with milk and sugar", 1, "cup", 90, 3, 3, 13, 0, True), ("Sweet lassi", 1, "glass", 220, 8, 7, 32, 0, True),
    ("Badam milk", 1, "glass", 230, 8, 8, 32, 1, True), ("Sugarcane juice", 1, "glass", 180, 0.5, 0.2, 45, 0, True),
    ("Orange juice, fresh", 1, "glass", 110, 1.7, 0.5, 26, 0.5, True), ("Cola / soft drink", 1, "can", 140, 0, 0, 35, 0, True),
    ("Lemon water with sugar", 1, "glass", 60, 0, 0, 15, 0, True), ("Green tea", 1, "cup", 2, 0, 0, 0, 0, True),
    ("Protein shake with toned milk", 1, "glass", 250, 32, 6, 16, 0, True), ("Beer", 330, "ml", 150, 1.6, 0, 13, 0, True),
    ("Skimmed milk", 250, "ml", 85, 8.5, 0.5, 12, 0, True), ("Soy milk, unsweetened", 250, "ml", 80, 7, 4, 4, 1, True),
    ("Almond milk, unsweetened", 250, "ml", 35, 1, 2.5, 1.5, 0.5, True),
    # Dairy and extras
    ("Hung curd", 100, "g", 110, 9, 5, 6, 0, True), ("Cheese slice", 1, "slice", 60, 3.6, 4.8, 0.8, 0, True),
    ("Mozzarella", 30, "g", 85, 6, 6, 1, 0, True), ("Khoya", 30, "g", 125, 6, 9, 5, 0, True),
    ("Condensed milk", 20, "g", 65, 1.6, 1.7, 11, 0, True), ("Mayonnaise", 15, "g", 100, 0.1, 11, 0.1, 0, True),
    ("Tomato ketchup", 15, "g", 17, 0.2, 0, 4, 0.1, True), ("Cornflakes", 30, "g", 115, 2, 0.3, 26, 1, True),
    ("Muesli", 40, "g", 150, 4, 3, 27, 3, True),
    # Fruit, vegetables, nuts and seeds
    ("Sapota (chikoo)", 100, "g", 83, 0.4, 1.1, 20, 5.3, True), ("Custard apple", 100, "g", 94, 2, 0.3, 24, 4.4, True),
    ("Jackfruit", 100, "g", 95, 1.7, 0.6, 23, 1.5, True), ("Muskmelon", 100, "g", 34, 0.8, 0.2, 8, 0.9, True),
    ("Pear", 1, "piece", 100, 0.6, 0.3, 27, 5.5, True), ("Kiwi", 1, "piece", 42, 0.8, 0.4, 10, 2, True),
    ("Strawberries", 100, "g", 32, 0.7, 0.3, 7.7, 2, True), ("Raisins", 30, "g", 90, 1, 0.1, 24, 1.1, True),
    ("Dried figs (anjeer)", 2, "piece", 50, 0.7, 0.2, 13, 2, True), ("Coconut, fresh", 30, "g", 106, 1, 10, 4.6, 2.7, True),
    ("Avocado", 100, "g", 160, 2, 15, 9, 7, True), ("Pistachios", 30, "g", 170, 6, 13.5, 8, 3, True),
    ("Sunflower seeds", 30, "g", 175, 6, 15, 6, 2.6, True), ("Sesame seeds", 9, "g", 52, 1.6, 4.5, 2, 1, True),
    ("Mixed salad", 150, "g", 40, 2, 0.3, 8, 3, True), ("Brinjal", 100, "g", 25, 1, 0.2, 6, 3, True),
    ("Drumstick (moringa pods)", 100, "g", 37, 2.1, 0.2, 8.5, 3.2, True), ("Capsicum", 100, "g", 20, 0.9, 0.2, 4.6, 1.7, True),
    ("Bitter gourd", 100, "g", 17, 1, 0.2, 3.7, 2.8, True), ("Ridge gourd", 100, "g", 20, 1.2, 0.2, 4.4, 1.1, True),
]


def q(s: str) -> str:
    return "'" + s.replace("'", "''") + "'"


names = [f[0].lower() for f in FOODS]
assert len(names) == len(set(names)), "duplicate food"
rows = ",\n".join(f"  ({q(n)}, {qty}, {q(u)}, {k}, {p}, {fat}, {c}, {fi}, {'true' if v else 'false'})" for n, qty, u, k, p, fat, c, fi, v in FOODS)
OUT.write_text(f"""-- Shaan Fitness · part 33: {len(FOODS)} more everyday foods for the general food list (written by scripts/make-foods.py).
-- Andhra and South Indian meals, North Indian dishes, snacks, sweets, drinks, fruit, nuts and eating out, in usual servings.
insert into public.foods (studio_id, name, quantity, unit, calories, protein, fats, carbs, fibre, is_veg, is_verified, source)
select null, x.name, x.q, x.u, x.kcal, x.p, x.f, x.c, x.fi, x.veg, true, 'gym' from (values
{rows}
) as x(name, q, u, kcal, p, f, c, fi, veg)
on conflict do nothing;
""")
print(f"wrote {OUT} ({len(FOODS)} foods)")
