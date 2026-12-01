const Category = require('../models/Category');
const { sendSuccess, sendError } = require('../utils/response.utils');

// Get all categories
exports.getAllCategories = async (req, res) => {
  try {
    const categories = await Category.find()
      .select('name description icon subcategories isPopular isFeatured level group')
      .lean()
      .sort({ level: 1, name: 1 });
    return sendSuccess(res, categories, 'Categories retrieved successfully');
  } catch (error) {
    return sendError(res, error.message, 500);
  }
};

// Get popular categories
exports.getPopularCategories = async (req, res) => {
  try {
    const categories = await Category.find({ isPopular: true })
      .select('name description icon subcategories isPopular isFeatured level')
      .lean()
      .sort({ name: 1 });
    return sendSuccess(res, categories, 'Popular categories retrieved successfully');
  } catch (error) {
    return sendError(res, error.message, 500);
  }
};

// Get featured categories
exports.getFeaturedCategories = async (req, res) => {
  try {
    const categories = await Category.find({ isFeatured: true })
      .select('name description icon subcategories isPopular isFeatured level')
      .lean()
      .sort({ name: 1 });
    return sendSuccess(res, categories, 'Featured categories retrieved successfully');
  } catch (error) {
    return sendError(res, error.message, 500);
  }
};

// Get categories by level
exports.getCategoriesByLevel = async (req, res) => {
  try {
    const { level } = req.params;
    const categories = await Category.find({ level: parseInt(level) })
      .select('name description icon subcategories isPopular isFeatured level')
      .lean()
      .sort({ name: 1 });
    return sendSuccess(res, categories, `Level ${level} categories retrieved successfully`);
  } catch (error) {
    return sendError(res, error.message, 500);
  }
};

// Get category by ID
exports.getCategoryById = async (req, res) => {
  try {
    const { id } = req.params;
    const category = await Category.findById(id)
      .select('name description icon subcategories isPopular isFeatured level group courses')
      .populate('courses', 'title thumbnail price duration level');
    
    if (!category) {
      return sendError(res, 'Category not found', 404);
    }
    
    return sendSuccess(res, category, 'Category retrieved successfully');
  } catch (error) {
    return sendError(res, error.message, 500);
  }
};

// Create new category
exports.createCategory = async (req, res) => {
  try {
    const { name, description, icon, subcategories, isPopular, isFeatured, level, group } = req.body;
    
    // Check if category already exists
    const existingCategory = await Category.findOne({ name });
    if (existingCategory) {
      return sendError(res, 'Category with this name already exists', 400);
    }
    
    const category = new Category({
      name,
      description,
      icon,
      subcategories,
      isPopular: isPopular || false,
      isFeatured: isFeatured || false,
      level: level || 1,
      group: group || 'other'
    });
    
    await category.save();
    return sendSuccess(res, category, 'Category created successfully', 201);
  } catch (error) {
    if (error.name === 'ValidationError') {
      return sendError(res, error.message, 400);
    }
    if (error.code === 11000) {
      return sendError(res, 'Category with this name already exists', 400);
    }
    console.error('Create Category Error:', error);
    return sendError(res, error.message + (error.stack ? ' ' + error.stack : ''), 500);
  }
};

// Update category
exports.updateCategory = async (req, res) => {
  try {
    const { id } = req.params;
    const updates = req.body;
    
    const category = await Category.findByIdAndUpdate(
      id,
      updates,
      { new: true, runValidators: true }
    );
    
    if (!category) {
      return sendError(res, 'Category not found', 404);
    }
    
    return sendSuccess(res, category, 'Category updated successfully');
  } catch (error) {
    return sendError(res, error.message, 500);
  }
};

// Delete category
exports.deleteCategory = async (req, res) => {
  try {
    const { id } = req.params;
    
    const category = await Category.findByIdAndDelete(id);
    
    if (!category) {
      return sendError(res, 'Category not found', 404);
    }
    
    return sendSuccess(res, null, 'Category deleted successfully');
  } catch (error) {
    return sendError(res, error.message, 500);
  }
};

// Search categories
exports.searchCategories = async (req, res) => {
  try {
    const { query } = req.query;
    
    if (!query) {
      return sendError(res, 'Search query is required', 400);
    }
    
    const categories = await Category.find({
      $text: { $search: query }
    })
      .select('name description icon subcategories isPopular isFeatured level')
      .lean()
      .sort({ score: { $meta: 'textScore' } });
    
    return sendSuccess(res, categories, 'Search results retrieved successfully');
  } catch (error) {
    return sendError(res, error.message, 500);
  }
};