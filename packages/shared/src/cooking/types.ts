export type CharacterStats = { strategy:number; chaos:number; temper:number; charm:number };
export type PantryItem = { id:string; name:string; unit:string; currentPriceNgn:number };
export type IngredientSelection = { pantryItemId:string; quantity:number };
export type IngredientSnapshot = IngredientSelection & { name:string; unit:string; unitPriceNgn:number; lineTotalNgn:number };
export type CookingInput = { dishName:string; portions:number; budgetRemainingNgn:number; ingredients:IngredientSnapshot[]; stats:CharacterStats; chaosBasePercent:number };
export type CookingResult = { spentNgn:number; remainingNgn:number; strategySavingNgn:number; disaster:boolean; disasterChancePercent:number; warnings:string[] };
export type MealRating = { taste:number; portions:number; budget:number; creativity:number };
export type MealAggregate = MealRating & { viewerCount:number };
