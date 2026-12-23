library(data.table)
food <- readstata13::read.dta13("Data/Nielsen/Price_quantity_indices_food.dta")
fwrite(as.data.table(food), "Data/Nielsen/price_quantity_indices_food.csv")
