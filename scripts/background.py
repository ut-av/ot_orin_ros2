#!/usr/bin/env python3
import sys
from PIL import Image, ImageDraw, ImageFont

def generate_image_with_text(text):
    # Image dimensions
    width, height = 800, 400
    
    # Create a new image with white background
    image = Image.new('RGB', (width, height), color='white')
    draw = ImageDraw.Draw(image)
    
    # Try to use a default font, fallback to default if not available
    try:
        font = ImageFont.truetype("arial.ttf", 40)
    except:
        font = ImageFont.load_default()
    
    # Get text bounding box to center it. Use textbbox when available, otherwise
    # fall back to textsize which works with the default bitmap font.
    try:
        bbox = draw.textbbox((0, 0), text, font=font)
        text_width = bbox[2] - bbox[0]
        text_height = bbox[3] - bbox[1]
    except Exception:
        text_width, text_height = draw.textsize(text, font=font)
    
    # Calculate position to center text
    x = (width - text_width) // 2
    y = (height - text_height) // 2
    
    # Draw text in black
    draw.text((x, y), text, fill='black', font=font)
    
    # Save the image
    output_filename = 'generated_text_image.png'
    image.save(output_filename)
    print(f"Image saved as {output_filename}")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("Usage: python background.py 'Your text here'")
        sys.exit(1)
    
    text = sys.argv[1]
    generate_image_with_text(text)