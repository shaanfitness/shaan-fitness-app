"""Writes supabase/migrations/20261209000048_diet_foods.sql: world foods for the general list, and what every general food
is (category, meals it suits, what it contains, cuisine), so the app can build a diet for any way of eating: vegetarian,
eggetarian, vegan, Jain, non-vegetarian, pescatarian, halal; balanced, high protein, low carb, keto, Mediterranean, low GI,
paleo; and without gluten, dairy, nuts, peanuts, soy, eggs, fish or shellfish.

Usage: python3 scripts/make-diet-foods.py
"""
import re
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "supabase" / "migrations" / "20261209000048_diet_foods.sql"
V, N = True, False
# World foods: name, quantity, unit, kcal, protein, fat, carbs, fibre, veg
WORLD = [
    ("Whole wheat pasta (cooked)", 100, "g", 124, 5.3, 0.5, 26.5, 4.5, V), ("Pasta, white (cooked)", 100, "g", 158, 5.8, 0.9, 31, 1.8, V),
    ("Couscous (cooked)", 100, "g", 112, 3.8, 0.2, 23, 1.4, V), ("Bulgur wheat (cooked)", 100, "g", 83, 3.1, 0.2, 18.6, 4.5, V),
    ("Buckwheat (cooked)", 100, "g", 92, 3.4, 0.6, 20, 2.7, V), ("Basmati rice (cooked)", 100, "g", 121, 3.5, 0.4, 25, 0.4, V),
    ("Sourdough bread", 1, "slice", 135, 5, 0.9, 26, 1.2, V), ("Whole wheat pita", 1, "piece", 170, 6.3, 1.7, 35, 4.7, V),
    ("Whole wheat tortilla", 1, "piece", 130, 4, 3.5, 21, 3, V), ("Corn tortilla", 1, "piece", 57, 1.5, 0.7, 12, 1.6, V),
    ("Bagel, plain", 1, "piece", 260, 10, 1.5, 51, 2, V), ("Rice cakes", 1, "piece", 35, 0.7, 0.3, 7.3, 0.4, V),
    ("Granola", 40, "g", 180, 4, 7, 26, 3, V), ("Porridge oats with milk", 1, "bowl", 250, 10, 6, 38, 4, V),
    ("Overnight oats with yogurt and berries", 1, "jar", 300, 15, 7, 45, 6, V), ("Scrambled eggs on toast", 1, "serving", 330, 18, 17, 25, 2, N),
    ("Avocado toast", 1, "slice", 230, 6, 12, 25, 6, V), ("Chia pudding with milk", 1, "cup", 220, 8, 11, 22, 10, V),
    ("Banana oat smoothie with milk", 1, "glass", 320, 12, 7, 54, 5, V), ("Fried eggs (2)", 1, "serving", 180, 12, 14, 1, 0, N),
    ("Hummus", 30, "g", 50, 2.4, 3, 4, 1.8, V), ("Falafel (3 pieces)", 3, "piece", 170, 6.8, 9, 16, 4.9, V),
    ("Lentil soup", 1, "cup", 180, 12, 3, 26, 8, V), ("Black beans (boiled)", 100, "g", 132, 8.9, 0.5, 23.7, 8.7, V),
    ("Edamame", 100, "g", 121, 11.9, 5.2, 8.9, 5.2, V), ("Tempeh", 100, "g", 192, 20.3, 10.8, 7.6, 0, V),
    ("Cottage cheese, low-fat", 100, "g", 72, 12.4, 1, 2.7, 0, V), ("Greek yogurt, plain (full-fat)", 100, "g", 97, 9, 5, 4, 0, V),
    ("Feta cheese", 30, "g", 79, 4.3, 6.4, 1.2, 0, V), ("Cheddar cheese", 30, "g", 120, 7, 10, 0.4, 0, V),
    ("Olive oil", 1, "tbsp", 119, 0, 13.5, 0, 0, V), ("Olives", 30, "g", 35, 0.2, 3.2, 1.8, 1, V),
    ("Coconut milk", 100, "ml", 230, 2.3, 24, 6, 2, V), ("Almond butter", 1, "tbsp", 98, 3.4, 8.9, 3, 1.6, V),
    ("Turkey breast (cooked)", 100, "g", 135, 30, 1, 0, 0, N), ("Lean beef (cooked)", 100, "g", 217, 26, 12, 0, 0, N),
    ("Pork loin (cooked)", 100, "g", 242, 27, 14, 0, 0, N), ("Lamb (cooked)", 100, "g", 258, 25.6, 16.5, 0, 0, N),
    ("Sardines, canned", 100, "g", 208, 24.6, 11.5, 0, 0, N), ("Mackerel / bangda (cooked)", 100, "g", 262, 23.9, 17.8, 0, 0, N),
    ("Grilled chicken salad", 1, "bowl", 300, 30, 14, 12, 4, N), ("Chicken wrap", 1, "piece", 400, 26, 14, 40, 3, N),
    ("Salmon sushi roll (8 pieces)", 1, "serving", 300, 12, 6, 50, 2, N), ("Miso soup", 1, "cup", 40, 3, 1, 5, 1, V),
    ("Tofu stir-fry with vegetables", 1, "cup", 220, 15, 13, 12, 4, V), ("Clear vegetable soup", 1, "bowl", 70, 2, 2, 11, 3, V),
    ("Green salad with olive oil", 1, "bowl", 120, 3, 9, 8, 4, V), ("Blueberries", 100, "g", 57, 0.7, 0.3, 14.5, 2.4, V),
    ("Mixed berries", 100, "g", 50, 1, 0.3, 12, 4, V), ("Peach", 1, "piece", 59, 1.4, 0.4, 14, 2.3, V), ("Plum", 1, "piece", 30, 0.5, 0.2, 7.5, 0.9, V),
    ("Zucchini", 100, "g", 17, 1.2, 0.3, 3.1, 1, V), ("Lettuce", 100, "g", 15, 1.4, 0.2, 2.9, 1.3, V), ("Kale", 100, "g", 49, 4.3, 0.9, 8.8, 3.6, V),
    ("Plant protein powder (check your brand)", 1, "scoop", 120, 22, 2, 4, 1, V),
]

# What each food is: category -------------------------------------------------------------------------------------------------
CAT = {
    "grain": ["Rice, white (cooked)", "Rice, brown (cooked)", "Foxtail millet (cooked)", "Quinoa (cooked)", "Ragi mudde (ragi ball)", "Jeera rice", "Bagara rice",
              "Veg pulao", "Lemon rice", "Pulihora (tamarind rice)", "Curd rice", "Whole wheat pasta (cooked)", "Pasta, white (cooked)", "Couscous (cooked)",
              "Bulgur wheat (cooked)", "Buckwheat (cooked)", "Basmati rice (cooked)"],
    "bread": ["Phulka / roti (no oil)", "Chapati (with oil)", "Paratha, plain", "Aloo paratha", "Jowar roti", "Bajra roti", "Naan", "Butter naan", "Puri",
              "Brown bread", "White bread", "Multigrain bread", "Pav", "Sourdough bread", "Whole wheat pita", "Whole wheat tortilla", "Corn tortilla", "Bagel, plain"],
    "tiffin": ["Idli", "Plain dosa", "Masala dosa", "Rava dosa", "Set dosa", "Ragi dosa", "Onion uttapam", "Pesarattu", "Upma", "Semiya upma", "Poha (cooked)",
               "Ven pongal", "Rava idli", "Medu vada", "Oats (dry)", "Muesli", "Cornflakes", "Dhokla (2 pieces)", "Granola", "Porridge oats with milk",
               "Overnight oats with yogurt and berries", "Scrambled eggs on toast", "Avocado toast", "Chia pudding with milk"],
    "dal": ["Moong dal (cooked)", "Masoor dal (cooked)", "Toor dal (cooked)", "Pappu (dal tadka)", "Tomato pappu", "Palakura pappu (spinach dal)", "Sambar",
            "Chana masala", "Rajma masala", "Dal makhani", "Chickpeas / chana (boiled)", "Rajma (boiled)", "Lentil soup", "Black beans (boiled)"],
    "protein": ["Egg, whole", "Egg white", "Omelette (2 eggs)", "Egg bhurji (2 eggs)", "Egg white omelette (4 whites)", "Egg curry (2 eggs)", "Fried eggs (2)",
                "Chicken breast (cooked)", "Chicken thigh (cooked)", "Chicken curry", "Andhra chicken fry", "Chicken 65", "Tandoori chicken (leg piece)",
                "Chicken liver (cooked)", "Mutton / goat (cooked)", "Mutton curry", "Keema", "Fish fillet, lean (cooked)", "Fish curry (Andhra style)", "Fish fry",
                "Rohu fish (cooked)", "Salmon (cooked)", "Tuna, canned in water", "Prawns (cooked)", "Prawn curry", "Crab curry", "Paneer", "Paneer bhurji",
                "Palak paneer", "Kadai paneer", "Paneer butter masala", "Tofu", "Soya chunks curry", "Soya chunks (dry)", "Whey protein (check your brand)",
                "Plant protein powder (check your brand)", "Greek yogurt, plain (non-fat)", "Greek yogurt, plain (full-fat)", "Hung curd", "Moong sprouts",
                "Sprouts salad", "Edamame", "Tempeh", "Cottage cheese, low-fat", "Turkey breast (cooked)", "Lean beef (cooked)", "Pork loin (cooked)",
                "Lamb (cooked)", "Sardines, canned", "Mackerel / bangda (cooked)", "Tofu stir-fry with vegetables"],
    "curry": ["Aloo fry", "Aloo gobi", "Bendakaya fry (okra)", "Dondakaya fry (ivy gourd)", "Cabbage poriyal", "Mixed vegetable curry", "Gutti vankaya curry",
              "Majjiga pulusu", "Rasam", "Clear vegetable soup", "Miso soup"],
    "veg": ["Spinach", "Broccoli", "Cucumber", "Tomato", "Carrot", "Beetroot", "Potato (boiled)", "Sweet potato (boiled)", "Sweet corn (boiled)", "Cabbage", "Cauliflower", "Green beans", "Okra / bhindi",
            "Bottle gourd / lauki", "Mushroom", "Green peas (boiled)", "Brinjal", "Drumstick (moringa pods)", "Capsicum", "Bitter gourd", "Ridge gourd",
            "Mixed salad", "Zucchini", "Lettuce", "Kale", "Green salad with olive oil"],
    "fruit": ["Banana", "Apple", "Orange", "Papaya", "Watermelon", "Guava", "Mango", "Pomegranate", "Grapes", "Pineapple", "Dates", "Sapota (chikoo)",
              "Custard apple", "Jackfruit", "Muskmelon", "Pear", "Kiwi", "Strawberries", "Raisins", "Dried figs (anjeer)", "Avocado", "Blueberries", "Mixed berries",
              "Peach", "Plum"],
    "dairy": ["Milk, toned", "Milk, whole (cow)", "Skimmed milk", "Curd / dahi", "Buttermilk / chaas", "Soy milk, unsweetened", "Almond milk, unsweetened",
              "Cheese slice", "Mozzarella", "Feta cheese", "Cheddar cheese"],
    "ingredient": ["Ragi flour", "Khoya", "Jaggery", "Onion"],
    "nuts": ["Almonds", "Walnuts", "Cashews", "Peanuts (raw)", "Pistachios", "Flax seeds", "Chia seeds", "Pumpkin seeds", "Sunflower seeds", "Sesame seeds",
             "Peanut butter", "Almond butter", "Roasted chana", "Makhana, roasted", "Coconut, fresh"],
    "fat": ["Ghee", "Butter", "Cooking oil", "Mayonnaise", "Olive oil", "Olives", "Coconut milk"],
    "sweet": ["Sugar", "Honey", "Gulab jamun", "Rasgulla", "Besan laddu", "Kaju katli", "Jalebi", "Payasam / kheer", "Suji halwa", "Mysore pak",
              "Ice cream, vanilla", "Dark chocolate 70%", "Milk chocolate", "Pootharekulu", "Bobbatlu (puran poli)", "Ariselu", "Condensed milk", "Peanut chikki"],
    "snack": ["Samosa", "Mirchi bajji", "Onion pakoda", "Pani puri (6 pieces)", "Bhel puri", "Vada pav", "Murukku", "Banana chips", "Marie biscuit",
              "Digestive biscuit", "Popcorn, plain", "Protein bar (check your brand)", "Instant noodles", "Mysore bonda", "Punugulu (5 pieces)", "French fries (medium)",
              "Rice cakes", "Falafel (3 pieces)"],
    "drink": ["Tea with milk and 1 tsp sugar", "Black coffee", "Green tea", "Filter coffee with milk and sugar", "Coconut water", "Orange juice, fresh",
              "Sugarcane juice", "Cola / soft drink", "Lemon water with sugar", "Beer", "Protein shake with toned milk", "Sweet lassi", "Badam milk",
              "Banana oat smoothie with milk"],
    "meal": ["Chicken biryani", "Mutton biryani", "Egg biryani", "Veg biryani", "Chicken fried rice", "Veg fried rice", "Veg hakka noodles", "Pizza, cheese",
             "Veg burger", "Chicken burger", "Chicken shawarma", "Veg grilled sandwich", "Veg momos (6 pieces)", "Chicken momos (6 pieces)", "Pav bhaji",
             "Grilled chicken salad", "Chicken wrap", "Salmon sushi roll (8 pieces)"],
    "condiment": ["Coconut chutney", "Peanut chutney", "Tomato chutney", "Gongura pachadi", "Avakaya (mango pickle)", "Tomato ketchup", "Hummus"],
}
MEALS = {"grain": "ld", "bread": "bld", "tiffin": "b", "dal": "ld", "protein": "ld", "curry": "ld", "veg": "ld", "fruit": "bs", "dairy": "bs", "nuts": "bs",
         "fat": "bld", "sweet": "", "ingredient": "", "snack": "s", "drink": "bs", "meal": "ld", "condiment": "bld"}
MEAL_EXTRA = {  # foods that also suit other meals
    "b": ["Egg, whole", "Egg white", "Omelette (2 eggs)", "Egg bhurji (2 eggs)", "Egg white omelette (4 whites)", "Fried eggs (2)", "Paneer bhurji", "Whey protein (check your brand)",
          "Plant protein powder (check your brand)", "Greek yogurt, plain (non-fat)", "Greek yogurt, plain (full-fat)", "Hung curd", "Moong sprouts", "Sprouts salad",
          "Cottage cheese, low-fat", "Tofu", "Curd / dahi", "Brown bread", "Multigrain bread", "White bread", "Sourdough bread", "Whole wheat tortilla", "Chapati (with oil)"],
    "s": ["Whey protein (check your brand)", "Plant protein powder (check your brand)", "Greek yogurt, plain (non-fat)", "Greek yogurt, plain (full-fat)", "Hung curd",
          "Moong sprouts", "Sprouts salad", "Edamame", "Cottage cheese, low-fat", "Egg, whole", "Egg white", "Buttermilk / chaas", "Curd / dahi", "Clear vegetable soup",
          "Cucumber", "Carrot", "Hummus", "Chia pudding with milk", "Protein shake with toned milk", "Paneer"],
    "l": ["Curd / dahi", "Buttermilk / chaas", "Mixed salad", "Green salad with olive oil", "Avakaya (mango pickle)", "Gongura pachadi"],
    "d": ["Curd / dahi", "Mixed salad", "Green salad with olive oil"],
}

# What a food contains, from its name, then fixes ---------------------------------------------------------------------------------
def has(name: str, *words: str) -> bool:
    return any(re.search(rf"\b{w}", name, re.I) for w in words)


SOUTH = ["Idli", "Plain dosa", "Masala dosa", "Rava dosa", "Set dosa", "Ragi dosa", "Onion uttapam", "Pesarattu", "Upma", "Semiya upma", "Ven pongal", "Rava idli",
         "Medu vada", "Mysore bonda", "Punugulu (5 pieces)", "Lemon rice", "Pulihora (tamarind rice)", "Curd rice", "Coconut chutney", "Peanut chutney", "Tomato chutney",
         "Gongura pachadi", "Avakaya (mango pickle)", "Sambar", "Rasam", "Pappu (dal tadka)", "Tomato pappu", "Palakura pappu (spinach dal)", "Majjiga pulusu",
         "Gutti vankaya curry", "Bendakaya fry (okra)", "Dondakaya fry (ivy gourd)", "Aloo fry", "Cabbage poriyal", "Andhra chicken fry", "Fish curry (Andhra style)",
         "Chicken 65", "Bagara rice", "Ragi mudde (ragi ball)", "Pootharekulu", "Bobbatlu (puran poli)", "Ariselu", "Mysore pak", "Filter coffee with milk and sugar",
         "Prawn curry", "Crab curry", "Mackerel / bangda (cooked)", "Murukku", "Banana chips", "Mirchi bajji", "Foxtail millet (cooked)"]
NORTH = ["Paratha, plain", "Aloo paratha", "Naan", "Butter naan", "Puri", "Chana masala", "Rajma masala", "Dal makhani", "Palak paneer", "Kadai paneer",
         "Paneer butter masala", "Aloo gobi", "Dhokla (2 pieces)", "Poha (cooked)", "Tandoori chicken (leg piece)", "Keema", "Mutton curry", "Samosa", "Pav bhaji",
         "Vada pav", "Bhel puri", "Pani puri (6 pieces)", "Sweet lassi", "Gulab jamun", "Jalebi", "Rasgulla", "Kaju katli", "Besan laddu", "Jowar roti", "Bajra roti",
         "Paneer bhurji", "Jeera rice", "Rajma (boiled)", "Chickpeas / chana (boiled)", "Suji halwa", "Pav"]
GLOBAL = [w[0] for w in WORLD] + ["Oats (dry)", "Muesli", "Cornflakes", "Quinoa (cooked)", "Salmon (cooked)", "Tuna, canned in water", "Avocado", "Greek yogurt, plain (non-fat)",
                                  "Broccoli", "Mushroom", "Strawberries", "Kiwi", "Peanut butter", "Mozzarella", "Pizza, cheese", "Veg burger", "Chicken burger",
                                  "French fries (medium)", "Veg hakka noodles", "Veg fried rice", "Chicken fried rice", "Veg momos (6 pieces)", "Chicken momos (6 pieces)",
                                  "Chicken shawarma", "Veg grilled sandwich", "Instant noodles", "Ice cream, vanilla", "Cola / soft drink", "Beer", "Mayonnaise",
                                  "Tomato ketchup", "Cheese slice", "Brown bread", "White bread", "Multigrain bread", "Black coffee", "Green tea", "Rice cakes"]

ROOT_DISHES = {  # cooked with potato, onion, garlic or ginger as usually made: not for Jain diets
    "Aloo fry", "Aloo gobi", "Aloo paratha", "Masala dosa", "Onion uttapam", "Upma", "Semiya upma", "Poha (cooked)", "Medu vada", "Pesarattu", "Punugulu (5 pieces)",
    "Onion pakoda", "Samosa", "Vada pav", "Pav bhaji", "Veg biryani", "Veg pulao", "Veg fried rice", "Bagara rice", "Paneer butter masala", "Kadai paneer",
    "Palak paneer", "Bendakaya fry (okra)", "Cabbage poriyal", "Dondakaya fry (ivy gourd)", "Tomato pappu", "Palakura pappu (spinach dal)", "Pappu (dal tadka)",
    "Sprouts salad", "Mixed salad", "Tomato chutney", "Gongura pachadi", "Avakaya (mango pickle)", "Sambar", "Rasam", "Chana masala", "Rajma masala", "Dal makhani",
    "Mixed vegetable curry", "Gutti vankaya curry", "Ven pongal", "French fries (medium)", "Veg hakka noodles", "Veg momos (6 pieces)", "Veg burger",
    "Veg grilled sandwich", "Bhel puri", "Pani puri (6 pieces)", "Soya chunks curry", "Lentil soup", "Falafel (3 pieces)", "Hummus", "Tofu stir-fry with vegetables",
    "Clear vegetable soup", "Mysore bonda", "Paneer bhurji", "Instant noodles", "Avocado toast", "Green salad with olive oil", "Majjiga pulusu", "Chickpeas / chana (boiled)",
}
ROOT_VEG = {"Potato (boiled)", "Sweet potato (boiled)", "Carrot", "Onion", "Beetroot"}
DAIRY = {"Milk, toned", "Milk, whole (cow)", "Skimmed milk", "Curd / dahi", "Buttermilk / chaas", "Cheese slice", "Mozzarella", "Khoya", "Feta cheese", "Cheddar cheese",
         "Ghee", "Butter", "Paneer", "Paneer bhurji", "Palak paneer", "Kadai paneer", "Paneer butter masala", "Greek yogurt, plain (non-fat)", "Greek yogurt, plain (full-fat)",
         "Hung curd", "Cottage cheese, low-fat", "Whey protein (check your brand)", "Protein shake with toned milk", "Sweet lassi", "Badam milk", "Tea with milk and 1 tsp sugar",
         "Filter coffee with milk and sugar", "Curd rice", "Majjiga pulusu", "Dal makhani", "Butter naan", "Ice cream, vanilla", "Milk chocolate", "Payasam / kheer",
         "Rasgulla", "Gulab jamun", "Kaju katli", "Mysore pak", "Besan laddu", "Suji halwa", "Pootharekulu", "Bobbatlu (puran poli)", "Ven pongal", "Pizza, cheese",
         "Veg burger", "Chicken burger", "Veg grilled sandwich", "Pav bhaji", "Condensed milk", "Porridge oats with milk", "Overnight oats with yogurt and berries",
         "Scrambled eggs on toast", "Chia pudding with milk", "Banana oat smoothie with milk", "Paratha, plain", "Aloo paratha", "Chicken wrap"}
GLUTEN = {"Phulka / roti (no oil)", "Chapati (with oil)", "Paratha, plain", "Aloo paratha", "Naan", "Butter naan", "Puri", "Brown bread", "White bread", "Multigrain bread",
          "Pav", "Sourdough bread", "Whole wheat pita", "Whole wheat tortilla", "Bagel, plain", "Upma", "Semiya upma", "Rava dosa", "Rava idli", "Oats (dry)", "Muesli",
          "Cornflakes", "Granola", "Porridge oats with milk", "Overnight oats with yogurt and berries", "Scrambled eggs on toast", "Avocado toast", "Banana oat smoothie with milk",
          "Marie biscuit", "Digestive biscuit", "Pizza, cheese", "Veg burger", "Chicken burger", "Samosa", "Veg momos (6 pieces)", "Chicken momos (6 pieces)",
          "Veg hakka noodles", "Instant noodles", "Veg grilled sandwich", "Pav bhaji", "Vada pav", "Bhel puri", "Pani puri (6 pieces)", "Suji halwa", "Bobbatlu (puran poli)",
          "Jalebi", "Protein bar (check your brand)", "Beer", "Couscous (cooked)", "Bulgur wheat (cooked)", "Whole wheat pasta (cooked)", "Pasta, white (cooked)",
          "Chicken shawarma", "Chicken wrap", "Gulab jamun", "Pootharekulu", "Miso soup"}
NUTS = {"Almonds", "Walnuts", "Cashews", "Pistachios", "Kaju katli", "Badam milk", "Almond milk, unsweetened", "Muesli", "Granola", "Almond butter", "Payasam / kheer"}
PEANUT = {"Peanuts (raw)", "Peanut butter", "Peanut chutney", "Peanut chikki", "Poha (cooked)", "Pulihora (tamarind rice)", "Bhel puri"}
SOY = {"Soya chunks curry", "Soya chunks (dry)", "Tofu", "Soy milk, unsweetened", "Edamame", "Tempeh", "Miso soup", "Tofu stir-fry with vegetables",
       "Plant protein powder (check your brand)", "Protein bar (check your brand)"}
SUGAR = set(CAT["sweet"]) | {"Cola / soft drink", "Sugarcane juice", "Lemon water with sugar", "Sweet lassi", "Badam milk", "Tea with milk and 1 tsp sugar",
                             "Filter coffee with milk and sugar", "Dates", "Raisins", "Granola", "Cornflakes", "Orange juice, fresh"}
HIGH_GI = {"Rice, white (cooked)", "Basmati rice (cooked)", "Jeera rice", "Bagara rice", "Lemon rice", "Pulihora (tamarind rice)", "Curd rice", "Veg pulao", "White bread",
           "Pav", "Puri", "Naan", "Butter naan", "Bagel, plain", "Pasta, white (cooked)", "Cornflakes", "Potato (boiled)", "Rava dosa", "Rava idli", "Upma", "Semiya upma",
           "Poha (cooked)", "Instant noodles", "Rice cakes", "Watermelon", "Mango", "Grapes", "Jackfruit", "Sapota (chikoo)", "Custard apple", "Dates", "Raisins",
           "Chicken biryani", "Mutton biryani", "Egg biryani", "Veg biryani", "Chicken fried rice", "Veg fried rice", "Veg hakka noodles", "Ragi mudde (ragi ball)",
           "Sweet corn (boiled)", "Pineapple"} | SUGAR
FRIED = {"Medu vada", "Mysore bonda", "Punugulu (5 pieces)", "Samosa", "Mirchi bajji", "Onion pakoda", "Puri", "Chicken 65", "Fish fry", "Banana chips", "Murukku",
         "French fries (medium)", "Jalebi", "Gulab jamun", "Falafel (3 pieces)", "Vada pav", "Ariselu"}


def contents(name: str, veg: bool) -> list[str]:
    t: set[str] = set()
    if has(name, "egg", "omelette", "mayonnaise"): t.add("egg")
    if has(name, "chicken", "mutton", "goat", "keema", "beef", "pork", "lamb", "turkey", "liver"): t.add("meat")
    if has(name, "beef"): t.add("beef")
    if has(name, "pork"): t.add("pork")
    if has(name, "fish", "salmon", "tuna", "rohu", "sardine", "mackerel", "sushi"): t.add("fish")
    if has(name, "prawn", "crab", "shrimp"): t.add("shellfish")
    if name == "Honey": t.add("honey")
    if name == "Beer": t.add("alcohol")
    for s, tag in ((DAIRY, "dairy"), (GLUTEN, "gluten"), (NUTS, "nuts"), (PEANUT, "peanut"), (SOY, "soy"), (SUGAR, "sugar"), (HIGH_GI, "highgi"), (FRIED, "fried")):
        if name in s: t.add(tag)
    if name in ROOT_DISHES or name in ROOT_VEG: t.add("root")
    if not veg and not t & {"egg", "meat", "fish", "shellfish"}: t.add("meat")
    return sorted(t)


def q(s: str) -> str:
    return "'" + s.replace("'", "''") + "'"


cat_of = {n: c for c, names in CAT.items() for n in names}
assert len(cat_of) == sum(len(v) for v in CAT.values()), "a food is in two categories"
world_names = {w[0] for w in WORLD}
missing = world_names - set(cat_of)
assert not missing, f"world foods without a category: {missing}"


ONLY = {  # foods eaten only at these meals
    "Brown bread": "b", "White bread": "b", "Multigrain bread": "b", "Sourdough bread": "b", "Bagel, plain": "b", "Pav": "b",
    "Naan": "ld", "Butter naan": "ld", "Whole wheat pita": "ld", "Whey protein (check your brand)": "bs", "Plant protein powder (check your brand)": "bs",
    "Protein shake with toned milk": "bs", "Moong sprouts": "bls", "Sprouts salad": "bls", "Potato (boiled)": "ld", "Sweet potato (boiled)": "lds",
}


def meals_of(name: str) -> str:
    if name in ONLY: return ONLY[name]
    m = set(MEALS[cat_of[name]])
    for k, names in MEAL_EXTRA.items():
        if name in names: m.add(k)
    if cat_of[name] in ("protein",) and not has(name, "curry", "fry", "65", "tandoori", "masala", "keema", "makhani"):
        m |= set()
    return "".join(x for x in "blds" if x in m)


def cuisine_of(name: str) -> str:
    return "south" if name in SOUTH else "north" if name in NORTH else "global" if name in GLOBAL else "any"


rows_world = ",\n".join(f"  ({q(n)}, {qty}, {q(u)}, {k}, {p}, {f}, {c}, {fi}, {'true' if v else 'false'})" for n, qty, u, k, p, f, c, fi, v in WORLD)
veg_of = {w[0]: w[8] for w in WORLD}
# The existing general foods' veg flags come from the database, so their tags are worked out there from these lists:
# meat/fish/egg words are by name; the rest by membership.
updates = []
for name, cat in sorted(cat_of.items()):
    veg = veg_of.get(name, not has(name, "chicken", "mutton", "goat", "keema", "fish", "salmon", "tuna", "rohu", "prawn", "crab", "egg", "omelette", "beef", "pork", "lamb", "turkey", "liver", "sardine", "mackerel", "sushi"))
    tags = contents(name, veg)
    updates.append(f"  ({q(name)}, {q(cat)}, {q(meals_of(name))}, {q(cuisine_of(name))}, array[{', '.join(q(x) for x in tags)}]::text[])")

OUT.write_text(f"""-- Shaan Fitness · part 34: what every food on the general list is, for making diets (written by scripts/make-diet-foods.py),
-- and {len(WORLD)} world foods (Mediterranean, continental, East Asian, high-protein staples).
--
-- category: grain, bread, tiffin (breakfast dishes), dal (pulses), protein, curry (vegetable dishes), veg, fruit, dairy, nuts,
--           fat, sweet, snack, drink, meal (a whole plate), condiment, ingredient (cooked with, not eaten as it is)
-- meals:    b breakfast, l lunch, d dinner, s snack
-- tags:     what it contains: egg, meat, beef, pork, fish, shellfish, dairy, honey, gluten, nuts, peanut, soy, root (potato, onion,
--           garlic, ginger: not for Jain diets), alcohol; and sugar, highgi, fried
-- cuisine:  south (Andhra and South Indian), north (North Indian), global, any
alter table public.foods add column if not exists category text;
alter table public.foods add column if not exists meals text;
alter table public.foods add column if not exists cuisine text;
alter table public.foods add column if not exists tags text[] not null default '{{}}';

insert into public.foods (studio_id, name, quantity, unit, calories, protein, fats, carbs, fibre, is_veg, is_verified, source)
select null, x.name, x.q, x.u, x.kcal, x.p, x.f, x.c, x.fi, x.veg, true, 'gym' from (values
{rows_world}
) as x(name, q, u, kcal, p, f, c, fi, veg)
on conflict do nothing;

update public.foods f set category = x.cat, meals = x.meals, cuisine = x.cuisine, tags = x.tags
from (values
{",\n".join(updates)}
) as x(name, cat, meals, cuisine, tags)
where f.studio_id is null and f.name = x.name;
""")
print(f"wrote {OUT} ({len(WORLD)} world foods, {len(updates)} foods described)")
