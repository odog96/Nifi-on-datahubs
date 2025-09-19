#!/bin/bash
# A script to set up and activate the Python virtual environment.
# Must be run with the source command:
# source setup.sh

# Exit immediately if any command fails
set -e

# 1. Create Virtual Environment if it doesn't exist
if [ ! -d ".venv" ]; then
    echo "Creating virtual environment..."
    python3 -m venv .venv
fi

# 2. Activate the Virtual Environment
echo "Activating virtual environment..."
source .venv/bin/activate

# 3. Install/Update Dependencies
echo "Installing or updating dependencies from requirements.txt..."
# Upgrade pip first, then install requirements
python3 -m pip install --upgrade pip
python3 -m pip install -r requirements.txt

echo "✅ Setup complete. The virtual environment is now active."